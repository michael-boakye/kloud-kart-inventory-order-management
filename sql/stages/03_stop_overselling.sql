-- ============================================================
-- STAGE 3: ATOMIC STOCK RESERVATION
-- ============================================================
--
-- DECISION:
-- Reserve stock using one atomic conditional UPDATE.
--
-- The UPDATE locks the product row. Concurrent buyers must
-- wait, and PostgreSQL rechecks the stock condition after
-- the preceding transaction completes.
--
-- The order, order item, stock reduction and audit record
-- belong to one transaction.
--
-- IMPORTANT:
-- The audit trigger and its supporting function are installed
-- in Stage 7. Do not call place_order until run_all.sql has
-- completed successfully.
--
-- Stage 7 retains this same function and audit implementation.
-- ============================================================

CREATE OR REPLACE FUNCTION public.place_order(
    p_customer_id BIGINT,
    p_product_id BIGINT,
    p_quantity INTEGER
)
RETURNS TABLE (
    success BOOLEAN,
    order_id BIGINT,
    message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_price NUMERIC(12,2);
    v_new_order_id INTEGER;
    v_log_id INTEGER;
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RETURN QUERY
        SELECT FALSE, NULL::BIGINT, 'invalid quantity'::TEXT;
        RETURN;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM customers c
        WHERE c.customer_id = p_customer_id
    ) THEN
        RETURN QUERY
        SELECT FALSE, NULL::BIGINT, 'customer not found'::TEXT;
        RETURN;
    END IF;

    -- Configure the audit trigger for this stock movement.
    PERFORM set_config('app.inventory_reason', 'sale', true);
    PERFORM set_config(
        'app.inventory_note',
        'Stock reserved for order placement',
        true
    );
    PERFORM set_config('app.last_inventory_log_id', '', true);

    -- Reserve stock atomically.
    UPDATE products
    SET stock_quantity = stock_quantity - p_quantity
    WHERE product_id = p_product_id
      AND stock_quantity >= p_quantity
    RETURNING price INTO v_price;

    IF NOT FOUND THEN
        PERFORM set_config('app.inventory_reason', '', true);
        PERFORM set_config('app.inventory_note', '', true);

        RETURN QUERY
        SELECT FALSE, NULL::BIGINT, 'out of stock'::TEXT;
        RETURN;
    END IF;

    IF v_price IS NULL THEN
        RAISE EXCEPTION 'Product % has no price', p_product_id;
    END IF;

    -- Create the order.
    INSERT INTO orders (
        customer_id,
        order_date,
        status,
        total_amount
    )
    VALUES (
        p_customer_id::INTEGER,
        NOW(),
        'pending',
        v_price * p_quantity
    )
    RETURNING orders.order_id INTO v_new_order_id;

    -- Record the purchased product.
    INSERT INTO order_items (
        order_id,
        product_id,
        quantity,
        unit_price
    )
    VALUES (
        v_new_order_id,
        p_product_id::INTEGER,
        p_quantity,
        v_price
    );

    -- Retrieve the log created automatically by the trigger.
    v_log_id := NULLIF(
        current_setting('app.last_inventory_log_id', true),
        ''
    )::INTEGER;

    IF v_log_id IS NULL THEN
        RAISE EXCEPTION 'Inventory audit record was not created';
    END IF;

    -- Link the audit record to the order.
    UPDATE inventory_log
    SET order_id = v_new_order_id
    WHERE log_id = v_log_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Could not link inventory audit record to order';
    END IF;

    PERFORM set_config('app.inventory_reason', '', true);
    PERFORM set_config('app.inventory_note', '', true);
    PERFORM set_config('app.last_inventory_log_id', '', true);

    RETURN QUERY
    SELECT
        TRUE,
        v_new_order_id::BIGINT,
        'order placed successfully'::TEXT;
END;
$$;
