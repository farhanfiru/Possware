-- ==============================================================================
-- Migration: Fix save_order_transaction & Enable Auto-Lowercase Customers
-- 2026-11-28
-- ==============================================================================

-- 1. Ensure columns exist on customers table
ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS total_orders INT NOT NULL DEFAULT 0;
ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS total_spent NUMERIC(10, 2) NOT NULL DEFAULT 0.00;
ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS last_order_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now());
ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now());

-- 2. Clean existing customer names to lowercase
UPDATE public.customers SET name = LOWER(TRIM(name)) WHERE name IS NOT NULL AND name <> LOWER(name);

-- 3. Replace save_order_transaction with exact correct schema & auto-lowercase customer handling
CREATE OR REPLACE FUNCTION public.save_order_transaction(p_order JSONB, p_items JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order_id UUID;
  v_existing_status TEXT;
  v_new_status TEXT;
  v_item RECORD;
  v_shop_id UUID;
  v_prod_id UUID;
  v_pid_text TEXT;
  v_sid_text TEXT;
  v_items_count INT;
  v_order_total NUMERIC(10, 2);
  v_order_subtotal NUMERIC(10, 2);
  v_calculated_subtotal NUMERIC(10, 2) := 0.00;
  v_item_subtotal NUMERIC(10, 2);
BEGIN
  v_order_id := (p_order->>'id')::UUID;
  v_new_status := COALESCE(p_order->>'status', 'OPEN');
  v_order_total := COALESCE((p_order->>'total_amount')::NUMERIC, 0.00);
  v_order_subtotal := COALESCE((p_order->>'subtotal')::NUMERIC, 0.00);
  v_items_count := COALESCE(jsonb_array_length(p_items), 0);

  IF v_items_count = 0 AND v_order_total > 0 THEN
    RAISE EXCEPTION 'Order % (ID %) rejected: total is % but items array is empty!',
      p_order->>'order_number', v_order_id, v_order_total;
  END IF;

  SELECT status::TEXT INTO v_existing_status 
  FROM public.orders 
  WHERE id = v_order_id 
  FOR UPDATE;

  -- Terminal Guard: COMPLETED/CANCELLED orders cannot be overwritten by stale replays
  IF v_existing_status IN ('COMPLETED', 'CANCELLED') THEN
    RETURN jsonb_build_object(
      'success', true,
      'order_id', v_order_id,
      'status', v_existing_status,
      'ignored_stale_replay', true
    );
  END IF;

  -- Row lock dining table to serialize concurrent attempts
  IF (p_order->>'order_type') = 'DINE_IN' AND NULLIF(TRIM(p_order->>'table_display'), '') IS NOT NULL AND v_new_status = 'OPEN' THEN
    DECLARE
      v_tbl_str TEXT := LOWER(TRIM(p_order->>'table_display'));
      v_tbl_short TEXT := REPLACE(v_tbl_str, 'table ', 't');
      v_conflict_id UUID;
      v_conflict_num TEXT;
    BEGIN
      PERFORM 1 FROM public.dining_tables
      WHERE LOWER(TRIM(table_name)) = v_tbl_str
         OR REPLACE(LOWER(TRIM(table_name)), 'table ', 't') = v_tbl_short
      FOR UPDATE;

      SELECT id, order_number INTO v_conflict_id, v_conflict_num
      FROM public.orders
      WHERE status = 'OPEN'
        AND id != v_order_id
        AND (
          LOWER(TRIM(table_display)) = v_tbl_str
          OR REPLACE(LOWER(TRIM(table_display)), 'table ', 't') = v_tbl_short
        )
      LIMIT 1;

      IF v_conflict_id IS NOT NULL THEN
        RAISE EXCEPTION 'TABLE_ALREADY_OCCUPIED: Table "%" was just occupied by Order #%.',
          p_order->>'table_display', v_conflict_num;
      END IF;
    END;
  END IF;

  -- Upsert Order Header
  INSERT INTO public.orders (
    id,
    order_number,
    order_type,
    status,
    customer_name,
    customer_phone,
    delivery_address,
    delivery_notes,
    subtotal,
    discount,
    tax,
    total_amount,
    created_at,
    updated_at,
    business_date,
    table_display
  ) VALUES (
    v_order_id,
    p_order->>'order_number',
    p_order->>'order_type',
    v_new_status::public.order_status_enum,
    CASE 
      WHEN p_order->>'customer_name' IS NOT NULL AND LENGTH(TRIM(p_order->>'customer_name')) > 0 
      THEN LOWER(TRIM(p_order->>'customer_name')) 
      ELSE NULL 
    END,
    NULLIF(TRIM(p_order->>'customer_phone'), ''),
    NULLIF(TRIM(p_order->>'delivery_address'), ''),
    NULLIF(TRIM(p_order->>'delivery_notes'), ''),
    v_order_subtotal,
    COALESCE((p_order->>'discount')::NUMERIC, 0.00),
    COALESCE((p_order->>'tax')::NUMERIC, 0.00),
    v_order_total,
    COALESCE((p_order->>'created_at')::TIMESTAMPTZ, NOW()),
    NOW(),
    NULLIF(TRIM(p_order->>'business_date'), '')::DATE,
    NULLIF(TRIM(p_order->>'table_display'), '')
  )
  ON CONFLICT (id) DO UPDATE SET
    order_number = EXCLUDED.order_number,
    order_type = EXCLUDED.order_type,
    status = EXCLUDED.status,
    customer_name = EXCLUDED.customer_name,
    customer_phone = EXCLUDED.customer_phone,
    delivery_address = EXCLUDED.delivery_address,
    delivery_notes = EXCLUDED.delivery_notes,
    subtotal = EXCLUDED.subtotal,
    discount = EXCLUDED.discount,
    tax = EXCLUDED.tax,
    total_amount = EXCLUDED.total_amount,
    updated_at = NOW(),
    business_date = COALESCE(EXCLUDED.business_date, public.orders.business_date),
    table_display = COALESCE(EXCLUDED.table_display, public.orders.table_display);

  -- Atomic Items Replacement
  DELETE FROM public.order_items WHERE order_id = v_order_id;

  IF v_items_count > 0 THEN
    FOR v_item IN SELECT * FROM jsonb_to_recordset(p_items) AS x(
      id UUID,
      shop_id TEXT,
      product_id TEXT,
      product_name TEXT,
      quantity NUMERIC,
      unit_price NUMERIC,
      subtotal NUMERIC,
      notes TEXT,
      printed_quantity NUMERIC
    ) LOOP
      v_sid_text := TRIM(COALESCE(v_item.shop_id, ''));
      IF v_sid_text = '' THEN
        RAISE EXCEPTION 'Item "%" on order % is missing shop_id!', v_item.product_name, p_order->>'order_number';
      END IF;
      BEGIN
        v_shop_id := v_sid_text::UUID;
      EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Item "%" on order % has invalid shop_id "%"!', v_item.product_name, p_order->>'order_number', v_sid_text;
      END;

      v_pid_text := TRIM(COALESCE(v_item.product_id, ''));
      IF v_pid_text = '' OR v_pid_text ILIKE 'CUSTOM%' THEN
        v_prod_id := NULL;
      ELSE
        BEGIN
          v_prod_id := v_pid_text::UUID;
        EXCEPTION WHEN OTHERS THEN
          RAISE EXCEPTION 'Item "%" on order % has invalid product_id "%"!', v_item.product_name, p_order->>'order_number', v_pid_text;
        END;
      END IF;

      v_item_subtotal := COALESCE(v_item.subtotal, (COALESCE(v_item.quantity, 1) * COALESCE(v_item.unit_price, 0.0)));
      v_calculated_subtotal := v_calculated_subtotal + v_item_subtotal;

      INSERT INTO public.order_items (
        id,
        order_id,
        shop_id,
        product_id,
        product_name,
        quantity,
        unit_price,
        subtotal,
        notes,
        printed_quantity,
        created_at,
        updated_at
      ) VALUES (
        COALESCE(v_item.id, gen_random_uuid()),
        v_order_id,
        v_shop_id,
        v_prod_id,
        COALESCE(v_item.product_name, 'Unknown Item'),
        COALESCE(v_item.quantity, 1),
        COALESCE(v_item.unit_price, 0.00),
        v_item_subtotal,
        v_item.notes,
        COALESCE(v_item.printed_quantity, COALESCE(v_item.quantity, 1)),
        NOW(),
        NOW()
      );
    END LOOP;

    IF v_order_subtotal > 0 AND ABS(v_calculated_subtotal - v_order_subtotal) > 0.05 THEN
      RAISE EXCEPTION 'Order % item subtotals sum (%) does not match order subtotal (%)!',
        p_order->>'order_number', v_calculated_subtotal, v_order_subtotal;
    END IF;
  END IF;

  -- Upsert Customer Record with auto-lowercase and statistics
  IF p_order->>'customer_phone' IS NOT NULL AND LENGTH(TRIM(p_order->>'customer_phone')) > 0 THEN
    BEGIN
      INSERT INTO public.customers (phone, name, total_orders, total_spent, last_order_at)
      VALUES (
        TRIM(p_order->>'customer_phone'),
        LOWER(TRIM(COALESCE(p_order->>'customer_name', ''))),
        1,
        COALESCE((p_order->>'total_amount')::NUMERIC, 0.00),
        NOW()
      )
      ON CONFLICT (phone) DO UPDATE SET
        name = CASE 
          WHEN EXCLUDED.name <> '' THEN LOWER(EXCLUDED.name) 
          ELSE LOWER(public.customers.name) 
        END,
        total_orders = public.customers.total_orders + 1,
        total_spent = public.customers.total_spent + COALESCE(EXCLUDED.total_spent, 0.00),
        last_order_at = NOW();
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN jsonb_build_object(
    'status', 'success',
    'order_id', v_order_id,
    'order_number', p_order->>'order_number',
    'items_count', v_items_count,
    'total_amount', p_order->>'total_amount'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.save_order_transaction(JSONB, JSONB) TO authenticated;
