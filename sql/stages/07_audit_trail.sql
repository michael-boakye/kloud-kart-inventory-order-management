-- ============================================================
-- STAGE 7: INVENTORY AUDIT TRAIL
-- ============================================================
--
-- PURPOSE:
-- Record every actual product stock change with:
--   - quantity changed
--   - stock before and after
--   - movement reason
--   - explanatory note
--   - database actor
--   - transaction ID
--   - associated order ID for sales
--
-- HISTORICAL EXCEPTION:
-- 120 existing sales reference 111 products absent from
-- products. Preserve these records. Do not fabricate details.
--
-- DESIGN:
-- One AFTER UPDATE trigger records stock changes.
-- Controlled stock adjustments and order placement both use
-- this trigger. Neither function manually inserts a log row.
--
-- ============================================================


-- ============================================================
-- 1. EXTEND THE EXISTING INVENTORY AUDIT TABLE
-- ============================================================

ALTER TABLE public.inventory_log
    ADD COLUMN IF NOT EXISTS stock_before INTEGER,
    ADD COLUMN IF NOT EXISTS stock_after INTEGER,
    ADD COLUMN IF NOT EXISTS performed_by TEXT,
    ADD COLUMN IF NOT EXISTS order_id INTEGER,
    ADD COLUMN IF NOT EXISTS transaction_id BIGINT;


-- ============================================================
-- 2. CREATE THE AUTOMATIC STOCK-CHANGE AUDIT FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION public.log_product_stock_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_reason TEXT;
    v_note TEXT;
    v_log_id INTEGER;
BEGIN
    -- Do not log updates that leave stock unchanged.
    IF NEW.stock_quantity IS NOT DISTINCT FROM OLD.stock_quantity THEN
        RETURN NEW;
    END IF;

    -- Read transaction-local metadata supplied by the
    -- controlled adjustment or order-placement function.
    v_reason := NULLIF(
        current_setting('app.inventory_reason', true),
        ''
    );

    v_note := NULLIF(
        current_setting('app.inventory_note', true),
        ''
    );

    -- Direct database updates are still captured, but are
    -- identified as generic adjustments.
    IF v_reason IS NULL THEN
        v_reason := 'adjustment';
    END IF;

    IF v_note IS NULL THEN
        v_note := 'Stock changed through a direct database update';
    END IF;

    INSERT INTO public.inventory_log (
        product_id,
        change_qty,
        reason,
        created_at,
        note,
        stock_before,
        stock_after,
        performed_by,
        transaction_id
    )
    VALUES (
        NEW.product_id,
        NEW.stock_quantity - OLD.stock_quantity,
        v_reason,
        NOW(),
        v_note,
        OLD.stock_quantity,
        NEW.stock_quantity,
        SESSION_USER,
        txid_current()
    )
    RETURNING log_id INTO v_log_id;

    -- Make the generated audit ID available to the calling
    -- function within the current transaction.
    PERFORM set_config(
        'app.last_inventory_log_id',
        v_log_id::TEXT,
        true
    );

    RETURN NEW;
END;
$$;


-- ============================================================
-- 3. INSTALL THE STOCK-CHANGE TRIGGER
-- ============================================================

DROP TRIGGER IF EXISTS trg_product_stock_audit
ON public.products;

CREATE TRIGGER trg_product_stock_audit
AFTER UPDATE OF stock_quantity
ON public.products
FOR EACH ROW
WHEN (OLD.stock_quantity IS DISTINCT FROM NEW.stock_quantity)
EXECUTE FUNCTION public.log_product_stock_change();


-- ============================================================
-- 4. CONTROLLED FUNCTION FOR NON-SALE STOCK MOVEMENTS
-- ============================================================
--
-- Supported reasons:
--   restock, return, correction, damage, stock_take
--
-- Direction rules:
--   restock / return: positive quantity
--   damage: negative quantity
--   correction / stock_take: either direction
--
-- The product row is locked before the stock calculation.
-- The trigger creates the audit record automatically.
-- ============================================================

CREATE OR REPLACE FUNCTION public.adjust_product_stock(
    p_product_id BIGINT,
    p_change_qty INTEGER,
    p_reason TEXT,
    p_note TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_current_stock INTEGER;
    v_new_stock INTEGER;
    v_new_stock_bigint BIGINT;
    v_reason TEXT;
    v_log_id INTEGER;
BEGIN
    -- Validate the product identifier.
    IF p_product_id IS NULL THEN
        RAISE EXCEPTION 'Product ID is required';
    END IF;

    -- Validate the quantity.
    IF p_change_qty IS NULL OR p_change_qty = 0 THEN
        RAISE EXCEPTION 'Stock change quantity must not be zero';
    END IF;

    -- Validate the reason before normalising it.
    IF p_reason IS NULL OR TRIM(p_reason) = '' THEN
        RAISE EXCEPTION 'Stock movement reason is required';
    END IF;

    v_reason := LOWER(TRIM(p_reason));

    IF v_reason NOT IN (
        'restock',
        'return',
        'correction',
        'damage',
        'stock_take'
    ) THEN
        RAISE EXCEPTION 'Invalid stock movement reason: %', p_reason;
    END IF;

    -- Require a useful explanatory note.
    IF p_note IS NULL OR LENGTH(TRIM(p_note)) < 5 THEN
        RAISE EXCEPTION 'A meaningful stock movement note is required';
    END IF;

    -- Enforce movement direction.
    IF v_reason IN ('restock', 'return') AND p_change_qty < 0 THEN
        RAISE EXCEPTION '% requires a positive quantity', v_reason;
    END IF;

    IF v_reason = 'damage' AND p_change_qty > 0 THEN
        RAISE EXCEPTION 'Damage requires a negative quantity';
    END IF;

    -- Lock the product row before checking its current stock.
    SELECT stock_quantity
    INTO v_current_stock
    FROM public.products
    WHERE product_id = p_product_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product % does not exist', p_product_id;
    END IF;

    -- Calculate in BIGINT to prevent integer overflow.
    v_new_stock_bigint :=
        v_current_stock::BIGINT + p_change_qty::BIGINT;

    IF v_new_stock_bigint < 0 THEN
        RAISE EXCEPTION
            'Stock adjustment would make product % stock negative',
            p_product_id;
    END IF;

    IF v_new_stock_bigint > 2147483647 THEN
        RAISE EXCEPTION
            'Stock adjustment exceeds the supported stock quantity';
    END IF;

    -- Supply audit metadata to the trigger.
    PERFORM set_config('app.inventory_reason', v_reason, true);
    PERFORM set_config('app.inventory_note', TRIM(p_note), true);
    PERFORM set_config('app.last_inventory_log_id', '', true);

    -- Perform the stock change. The trigger records it.
    UPDATE public.products
    SET stock_quantity = v_new_stock_bigint::INTEGER
    WHERE product_id = p_product_id
    RETURNING stock_quantity INTO v_new_stock;

    -- Confirm that the trigger created the audit record.
    v_log_id := NULLIF(
        current_setting('app.last_inventory_log_id', true),
        ''
    )::INTEGER;

    IF v_log_id IS NULL THEN
        RAISE EXCEPTION 'Inventory audit record was not created';
    END IF;

    -- Clear transaction-local metadata.
    PERFORM set_config('app.inventory_reason', '', true);
    PERFORM set_config('app.inventory_note', '', true);
    PERFORM set_config('app.last_inventory_log_id', '', true);

    RETURN v_new_stock;
END;
$$;


-- ============================================================
-- 5. ORDER PLACEMENT WITH TRIGGER-BACKED AUDIT LOGGING
-- ============================================================
--
-- The conditional UPDATE is the atomic stock reservation.
-- PostgreSQL locks the affected product row and rechecks
-- the stock condition when concurrent updates are resolved.
--
-- The trigger creates the sale audit record.
-- This function retrieves that record and links it to the
-- order. It does not insert a second inventory log row.
--
-- The stock update, order, order item and audit linkage all
-- participate in the same transaction.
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
    -- Validate the requested quantity.
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RETURN QUERY
        SELECT FALSE, NULL::BIGINT, 'invalid quantity'::TEXT;
        RETURN;
    END IF;

    -- Confirm that the customer exists.
    IF p_customer_id IS NULL OR NOT EXISTS (
        SELECT 1
        FROM public.customers c
        WHERE c.customer_id = p_customer_id
    ) THEN
        RETURN QUERY
        SELECT FALSE, NULL::BIGINT, 'customer not found'::TEXT;
        RETURN;
    END IF;

    -- Configure the audit trigger for this sale.
    PERFORM set_config('app.inventory_reason', 'sale', true);
    PERFORM set_config(
        'app.inventory_note',
        'Stock reserved for order placement',
        true
    );
    PERFORM set_config('app.last_inventory_log_id', '', true);

    -- Reserve stock atomically.
    UPDATE public.products
    SET stock_quantity = stock_quantity - p_quantity
    WHERE product_id = p_product_id
      AND stock_quantity >= p_quantity
    RETURNING price INTO v_price;

    -- No matching row means the product does not exist
    -- or there is insufficient stock.
    IF NOT FOUND THEN
        PERFORM set_config('app.inventory_reason', '', true);
        PERFORM set_config('app.inventory_note', '', true);
        PERFORM set_config('app.last_inventory_log_id', '', true);

        RETURN QUERY
        SELECT FALSE, NULL::BIGINT, 'out of stock'::TEXT;
        RETURN;
    END IF;

    -- A missing price must not result in a completed order.
    -- Raising an exception rolls back the stock update and
    -- the trigger-created audit record.
    IF v_price IS NULL THEN
        RAISE EXCEPTION 'Product % has no price', p_product_id;
    END IF;

    -- Create the order.
    INSERT INTO public.orders (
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
    INSERT INTO public.order_items (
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

    -- Retrieve the audit record created by the trigger.
    v_log_id := NULLIF(
        current_setting('app.last_inventory_log_id', true),
        ''
    )::INTEGER;

    IF v_log_id IS NULL THEN
        RAISE EXCEPTION 'Inventory audit record was not created';
    END IF;

    -- Associate the sale movement with its order.
    UPDATE public.inventory_log
    SET order_id = v_new_order_id
    WHERE log_id = v_log_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Could not link inventory audit record to order';
    END IF;

    -- Clear transaction-local metadata.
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


-- ============================================================
-- 6. IMPLEMENTATION SUMMARY
-- ============================================================
--
-- New stock changes are recorded by trg_product_stock_audit.
--
-- adjust_product_stock():
--   - validates reason, direction, note and quantity
--   - locks the product row
--   - prevents negative stock and integer overflow
--   - confirms that an audit record was created
--
-- place_order():
--   - reserves stock atomically
--   - creates the order and order item
--   - relies on the same audit trigger
--   - links the generated audit record to the order
--
-- Historical audit rows are preserved. The newly added
-- metadata columns remain NULL for historical rows where
-- the original source did not contain that information.
--
-- Direct SQL stock updates are captured with the generic
-- reason 'adjustment' and a default explanatory note.
-- Controlled stock movements should use adjust_product_stock().
--
-- ============================================================
-- STAGE 7 COMPLETE
-- ============================================================
