-- ==============================================================================
-- CHEMBIKKAL FOOD COURT (CFC) POS - MASTER DATABASE SETUP SCRIPT
-- ==============================================================================
-- This single, self-contained SQL script can be pasted into the Supabase
-- SQL Editor on any brand-new Supabase project to recreate the entire backend:
--   1. Extensions & Custom Types (Enums)
--   2. Core Tables (shops, products, tables, orders, order_items, bills, bill_items, customers, void_refund_requests)
--   3. Performance & Reporting Indexes
--   4. Helper Functions & Stored Procedures (save_order_transaction atomic RPC)
--   5. Safety & Integrity Triggers (Payment Progression, Auto-fill, Order Progression, Customer Sync)
--   6. Financial & Analytical Views (daily_sales, daily_shop_sales, monthly_shop_sales, view_bill_details)
--   7. Row Level Security (RLS), Permissions & Realtime Publications
--   8. Initial Seed Data (4 Shops, 10 Tables, Full Menu Items)
-- ==============================================================================

-- ==============================================================================
-- SECTION 1: EXTENSIONS & ENUMS
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

DO $$ BEGIN
    CREATE TYPE public.order_status_enum AS ENUM ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED', 'CANCELLED');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE public.payment_method_enum AS ENUM ('CASH', 'UPI', 'CARD', 'OTHER');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE public.user_role_enum AS ENUM ('ADMIN', 'CASHIER', 'KITCHEN');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE public.table_status_enum AS ENUM ('AVAILABLE', 'OCCUPIED', 'MERGED', 'RESERVED');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

-- ==============================================================================
-- SECTION 2: CORE TABLES
-- ==============================================================================

-- 1. PROFILES
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    full_name TEXT NOT NULL,
    role public.user_role_enum NOT NULL DEFAULT 'CASHIER',
    phone TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 2. SHOPS
CREATE TABLE IF NOT EXISTS public.shops (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    code TEXT NOT NULL UNIQUE,
    description TEXT,
    status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE')),
    display_order INT NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 3. PRODUCTS
CREATE TABLE IF NOT EXISTS public.products (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    shop_id UUID NOT NULL REFERENCES public.shops(id) ON DELETE RESTRICT,
    name TEXT NOT NULL,
    description TEXT,
    category TEXT DEFAULT 'General',
    price NUMERIC(10, 2) NOT NULL CHECK (price >= 0),
    sku TEXT,
    image_url TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 4. DINING TABLES
CREATE TABLE IF NOT EXISTS public.dining_tables (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    table_number INT NOT NULL UNIQUE,
    table_name TEXT NOT NULL,
    capacity INT NOT NULL DEFAULT 4 CHECK (capacity > 0),
    status public.table_status_enum NOT NULL DEFAULT 'AVAILABLE',
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 5. ORDERS
CREATE TABLE IF NOT EXISTS public.orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_number TEXT NOT NULL UNIQUE,
    order_type TEXT NOT NULL, -- 'WALKIN', 'PARCEL', 'DINE_IN', 'DELIVERY'
    status public.order_status_enum NOT NULL DEFAULT 'OPEN',
    table_display TEXT,
    business_date DATE,
    
    -- Customer info
    customer_name TEXT,
    customer_phone TEXT,
    delivery_address TEXT,
    delivery_notes TEXT,
    
    -- Aggregated Financials
    subtotal NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (subtotal >= 0),
    discount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (discount >= 0),
    tax NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (tax >= 0),
    total_amount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (total_amount >= 0),
    
    created_by UUID REFERENCES auth.users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    completed_at TIMESTAMPTZ
);

-- 6. ORDER ITEMS
CREATE TABLE IF NOT EXISTS public.order_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    shop_id UUID NOT NULL REFERENCES public.shops(id) ON DELETE RESTRICT,
    product_id UUID REFERENCES public.products(id) ON DELETE SET NULL,
    product_name TEXT NOT NULL,
    quantity NUMERIC(10, 2) NOT NULL DEFAULT 1 CHECK (quantity > 0),
    unit_price NUMERIC(10, 2) NOT NULL CHECK (unit_price >= 0),
    subtotal NUMERIC(10, 2) NOT NULL CHECK (subtotal >= 0),
    notes TEXT,
    printed_quantity NUMERIC(10, 2) NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 7. BILLS
CREATE TABLE IF NOT EXISTS public.bills (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    bill_number TEXT NOT NULL UNIQUE,
    order_id UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
    subtotal NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (subtotal >= 0),
    discount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (discount >= 0),
    tax NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (tax >= 0),
    total_amount NUMERIC(10, 2) NOT NULL CHECK (total_amount >= 0),
    paid_amount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (paid_amount >= 0),
    cash_amount NUMERIC(10, 2) DEFAULT 0.00,
    upi_amount NUMERIC(10, 2) DEFAULT 0.00,
    payment_method TEXT NOT NULL DEFAULT 'CASH',
    payment_status TEXT NOT NULL DEFAULT 'PAID',
    status TEXT NOT NULL DEFAULT 'PAID',
    business_date DATE,
    printed_at TIMESTAMPTZ,
    current_version INT NOT NULL DEFAULT 1,
    created_by UUID REFERENCES auth.users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 8. BILL ITEMS
CREATE TABLE IF NOT EXISTS public.bill_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    bill_id UUID NOT NULL REFERENCES public.bills(id) ON DELETE CASCADE,
    shop_id UUID NOT NULL REFERENCES public.shops(id) ON DELETE RESTRICT,
    product_id UUID REFERENCES public.products(id) ON DELETE SET NULL,
    product_name TEXT NOT NULL,
    quantity INT NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(10, 2) NOT NULL CHECK (unit_price >= 0),
    subtotal NUMERIC(10, 2) NOT NULL CHECK (subtotal >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    CONSTRAINT uq_bill_items_product UNIQUE (bill_id, product_id)
);

-- 9. CUSTOMERS
CREATE TABLE IF NOT EXISTS public.customers (
    phone TEXT PRIMARY KEY,
    name TEXT,
    total_orders INT NOT NULL DEFAULT 0,
    total_spent NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
    last_order_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 10. VOID / REFUND APPROVAL REQUESTS
CREATE TABLE IF NOT EXISTS public.void_refund_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    bill_id UUID NOT NULL REFERENCES public.bills(id) ON DELETE CASCADE,
    request_type TEXT NOT NULL CHECK (request_type IN ('VOID', 'REFUND')),
    reason TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'APPROVED', 'REJECTED')),
    requested_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    approved_at TIMESTAMPTZ,
    approved_by UUID REFERENCES auth.users(id),
    notes TEXT
);

-- ==============================================================================
-- SECTION 3: PERFORMANCE INDEXES
-- ==============================================================================

CREATE INDEX IF NOT EXISTS idx_orders_status ON public.orders(status);
CREATE INDEX IF NOT EXISTS idx_orders_created_at ON public.orders(created_at);
CREATE INDEX IF NOT EXISTS idx_orders_business_date ON public.orders(business_date);

CREATE INDEX IF NOT EXISTS idx_order_items_order_id ON public.order_items(order_id);
CREATE INDEX IF NOT EXISTS idx_order_items_shop_id ON public.order_items(shop_id);

CREATE INDEX IF NOT EXISTS idx_bills_order_id ON public.bills(order_id);
CREATE INDEX IF NOT EXISTS idx_bills_business_date ON public.bills(business_date);
CREATE INDEX IF NOT EXISTS idx_bills_created_at ON public.bills(created_at);
CREATE INDEX IF NOT EXISTS idx_bills_status ON public.bills(status);

CREATE INDEX IF NOT EXISTS idx_bill_items_bill_id ON public.bill_items(bill_id);
CREATE INDEX IF NOT EXISTS idx_bill_items_shop_id ON public.bill_items(shop_id);
CREATE INDEX IF NOT EXISTS idx_bill_items_created_at ON public.bill_items(created_at);

CREATE INDEX IF NOT EXISTS idx_dining_tables_status ON public.dining_tables(status);
CREATE INDEX IF NOT EXISTS idx_dining_tables_number ON public.dining_tables(table_number);

CREATE INDEX IF NOT EXISTS idx_void_refund_status ON public.void_refund_requests(status);

-- ==============================================================================
-- SECTION 4: HELPER FUNCTIONS & ATOMIC RPC
-- ==============================================================================

-- 1. Calculate Business Date (Cutoff: 5:00 AM IST)
CREATE OR REPLACE FUNCTION public.calculate_business_date(p_time TIMESTAMPTZ DEFAULT now())
RETURNS DATE AS $$
BEGIN
    RETURN ((p_time AT TIME ZONE 'Asia/Kolkata') - INTERVAL '5 hours')::DATE;
END;
$$ LANGUAGE plpgsql IMMUTABLE;

-- 2. Generate Daily Bill Number ('001', '002', ...)
CREATE OR REPLACE FUNCTION public.generate_bill_number()
RETURNS TEXT AS $$
DECLARE
    v_biz_date DATE := public.calculate_business_date(now());
    v_count INT;
BEGIN
    SELECT COUNT(*) INTO v_count 
    FROM public.bills 
    WHERE business_date = v_biz_date;
    RETURN lpad((v_count + 1)::text, 3, '0');
END;
$$ LANGUAGE plpgsql;

-- 3. Atomic Order & Items Save Function (Phase 1 RPC)
CREATE OR REPLACE FUNCTION save_order_transaction(p_order JSONB, p_items JSONB)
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

  -- Payload Validation
  IF v_items_count = 0 AND v_order_total > 0 THEN
    RAISE EXCEPTION 'Order % (ID %) rejected: total is % but items array is empty!',
      p_order->>'order_number', v_order_id, v_order_total;
  END IF;

  -- Lock existing order row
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

  -- Table Concurrency Guard: For DINE_IN orders, verify table is not already occupied by another active OPEN order
  IF (p_order->>'order_type') = 'DINE_IN' AND NULLIF(TRIM(p_order->>'table_display'), '') IS NOT NULL AND v_new_status = 'OPEN' THEN
    DECLARE
      v_tbl_str TEXT := LOWER(TRIM(p_order->>'table_display'));
      v_tbl_short TEXT := REPLACE(v_tbl_str, 'table ', 't');
      v_conflict_id UUID;
      v_conflict_num TEXT;
    BEGIN
      -- Row Lock on dining_tables: Serializes concurrent attempts to book the same table!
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
    NULLIF(TRIM(p_order->>'customer_name'), ''),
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

  -- Upsert Customer Record
  IF p_order->>'customer_phone' IS NOT NULL AND LENGTH(TRIM(p_order->>'customer_phone')) > 0 THEN
    BEGIN
      INSERT INTO public.customers (phone, name, last_order_at)
      VALUES (
        TRIM(p_order->>'customer_phone'),
        COALESCE(TRIM(p_order->>'customer_name'), ''),
        NOW()
      )
      ON CONFLICT (phone) DO UPDATE SET
        name = CASE WHEN EXCLUDED.name <> '' THEN EXCLUDED.name ELSE public.customers.name END,
        last_order_at = NOW();
    EXCEPTION WHEN OTHERS THEN
      -- Optional customer upsert issue should never abort the order
    END;
  END IF;

  -- Safe enum cast for dining table status
  IF (p_order->>'order_type') = 'DINE_IN' AND NULLIF(TRIM(p_order->>'table_display'), '') IS NOT NULL THEN
    BEGIN
      UPDATE public.dining_tables
      SET status = CASE WHEN v_new_status = 'OPEN' THEN 'OCCUPIED'::public.table_status_enum ELSE 'AVAILABLE'::public.table_status_enum END
      WHERE LOWER(TRIM(table_name)) = LOWER(TRIM(p_order->>'table_display'))
         OR REPLACE(LOWER(TRIM(table_name)), 'table ', 't') = REPLACE(LOWER(TRIM(p_order->>'table_display')), 'table ', 't');
    EXCEPTION WHEN OTHERS THEN
      BEGIN
        UPDATE public.dining_tables
        SET status = CASE WHEN v_new_status = 'OPEN' THEN 'OCCUPIED'::table_status_enum ELSE 'AVAILABLE'::table_status_enum END
        WHERE LOWER(TRIM(table_name)) = LOWER(TRIM(p_order->>'table_display'))
           OR REPLACE(LOWER(TRIM(table_name)), 'table ', 't') = REPLACE(LOWER(TRIM(p_order->>'table_display')), 'table ', 't');
      EXCEPTION WHEN OTHERS THEN
        NULL;
      END;
    END;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'order_id', v_order_id,
    'items_count', v_items_count
  );
END;
$$;

-- ==============================================================================
-- SECTION 5: SAFETY & INTEGRITY TRIGGERS
-- ==============================================================================

-- 1. Bill Payment Progression Trigger (Blocks Stale PAID -> UNPAID Replays)
CREATE OR REPLACE FUNCTION public.trg_fn_enforce_bill_payment_progression()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF OLD.payment_status = 'PAID' AND NEW.payment_status = 'UNPAID' THEN
    IF NEW.status NOT IN ('CANCELLED', 'VOID_PENDING', 'REFUND_PENDING', 'REFUNDED') THEN
      RAISE WARNING 'Blocked stale overwrite on Bill % (ID %): keeping PAID', NEW.bill_number, NEW.id;
      NEW.payment_status := OLD.payment_status;
      NEW.status := OLD.status;
      NEW.paid_amount := OLD.paid_amount;
      NEW.cash_amount := OLD.cash_amount;
      NEW.upi_amount := OLD.upi_amount;
      NEW.payment_method := OLD.payment_method;
      RETURN NEW;
    END IF;
  END IF;

  IF COALESCE(OLD.paid_amount, 0) > 0 AND COALESCE(NEW.paid_amount, 0) = 0 THEN
    IF NEW.status NOT IN ('CANCELLED', 'VOID_PENDING', 'REFUND_PENDING', 'REFUNDED') THEN
      RAISE WARNING 'Blocked revenue wipeout on Bill %: keeping paid_amount %', NEW.bill_number, OLD.paid_amount;
      NEW.paid_amount := OLD.paid_amount;
      NEW.cash_amount := OLD.cash_amount;
      NEW.upi_amount := OLD.upi_amount;
      NEW.payment_method := OLD.payment_method;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_bill_payment_progression_trigger ON public.bills;
DROP TRIGGER IF EXISTS trg_enforce_bill_payment_progression ON public.bills;

CREATE TRIGGER trg_enforce_bill_payment_progression
  BEFORE UPDATE ON public.bills
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_enforce_bill_payment_progression();

-- 2. Auto-Fill Payment Amounts Trigger
CREATE OR REPLACE FUNCTION public.trg_fn_auto_fill_payment_amounts()
RETURNS TRIGGER AS $$
DECLARE
    v_notes TEXT;
    v_cash NUMERIC(10,2);
    v_upi NUMERIC(10,2);
BEGIN
    IF (COALESCE(NEW.cash_amount, 0) = 0 AND COALESCE(NEW.upi_amount, 0) = 0) THEN
        IF UPPER(COALESCE(NEW.payment_method, '')) = 'SPLIT' THEN
            IF NEW.order_id IS NOT NULL THEN
                SELECT delivery_notes INTO v_notes FROM public.orders WHERE id = NEW.order_id;
                IF v_notes IS NOT NULL AND v_notes ~ 'SPLIT:' THEN
                    v_cash := SUBSTRING(v_notes FROM 'CASH=([0-9.]+)')::NUMERIC(10,2);
                    v_upi := SUBSTRING(v_notes FROM 'GPAY=([0-9.]+)')::NUMERIC(10,2);
                    IF v_cash IS NOT NULL OR v_upi IS NOT NULL THEN
                        NEW.cash_amount := COALESCE(v_cash, 0.00);
                        NEW.upi_amount := COALESCE(v_upi, 0.00);
                    END IF;
                END IF;
            END IF;
        ELSIF UPPER(COALESCE(NEW.payment_method, '')) IN ('UPI', 'GPAY', 'CARD', 'ONLINE') THEN
            NEW.upi_amount := COALESCE(NULLIF(NEW.paid_amount, 0), NEW.total_amount, 0.00);
            NEW.cash_amount := 0.00;
            NEW.payment_method := 'UPI';
        ELSIF UPPER(COALESCE(NEW.payment_method, '')) = 'CASH' 
           OR (COALESCE(NEW.paid_amount, 0) > 0 AND (NEW.payment_method IS NULL OR NEW.payment_method = 'PENDING')) THEN
            NEW.cash_amount := COALESCE(NULLIF(NEW.paid_amount, 0), NEW.total_amount, 0.00);
            NEW.upi_amount := 0.00;
        END IF;
    END IF;

    IF UPPER(COALESCE(NEW.payment_method, '')) = 'GPAY' THEN
        NEW.payment_method := 'UPI';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_auto_fill_payment_amounts ON public.bills;
CREATE TRIGGER trg_auto_fill_payment_amounts
BEFORE INSERT OR UPDATE ON public.bills
FOR EACH ROW
EXECUTE FUNCTION public.trg_fn_auto_fill_payment_amounts();

-- 3. One-Way Order Status Progression Trigger
CREATE OR REPLACE FUNCTION public.trg_enforce_order_status_progression()
RETURNS TRIGGER AS $$
BEGIN
  IF OLD.status IN ('COMPLETED', 'CANCELLED') AND NEW.status IN ('OPEN', 'IN_PROGRESS', 'READY') THEN
    NEW.status := OLD.status;
    NEW.completed_at := COALESCE(NEW.completed_at, OLD.completed_at);
  END IF;

  IF OLD.updated_at IS NOT NULL AND NEW.updated_at IS NOT NULL AND NEW.updated_at < OLD.updated_at THEN
    IF OLD.status IN ('COMPLETED', 'CANCELLED') THEN
      NEW.status := OLD.status;
      NEW.completed_at := OLD.completed_at;
    END IF;
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_enforce_order_status_progression_trigger ON public.orders;
CREATE TRIGGER trg_enforce_order_status_progression_trigger
BEFORE UPDATE ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.trg_enforce_order_status_progression();

-- 4. Customer Sync Trigger (Automatically keeps customers table updated)
CREATE OR REPLACE FUNCTION public.sync_order_customer()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_clean_phone TEXT;
    v_clean_name  TEXT;
BEGIN
    IF NEW.customer_phone IS NULL OR LENGTH(TRIM(NEW.customer_phone)) = 0 THEN
        RETURN NEW;
    END IF;

    v_clean_phone := TRIM(NEW.customer_phone);
    v_clean_name  := NULLIF(TRIM(COALESCE(NEW.customer_name, '')), '');

    INSERT INTO public.customers (phone, name, last_order_at)
    VALUES (
        v_clean_phone,
        v_clean_name,
        COALESCE(NEW.created_at, NOW())
    )
    ON CONFLICT (phone) DO UPDATE SET
        name = CASE 
            WHEN EXCLUDED.name IS NOT NULL AND EXCLUDED.name <> '' THEN EXCLUDED.name 
            ELSE public.customers.name 
        END,
        last_order_at = GREATEST(COALESCE(public.customers.last_order_at, EXCLUDED.last_order_at), EXCLUDED.last_order_at);

    UPDATE public.customers
    SET
        total_orders = (
            SELECT COUNT(*)
            FROM public.orders
            WHERE TRIM(customer_phone) = v_clean_phone
              AND status <> 'CANCELLED'
        ),
        total_spent = (
            SELECT COALESCE(SUM(total_amount), 0)
            FROM public.orders
            WHERE TRIM(customer_phone) = v_clean_phone
              AND status = 'COMPLETED'
        )
    WHERE phone = v_clean_phone;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_order_customer ON public.orders;
CREATE TRIGGER trg_sync_order_customer
AFTER INSERT OR UPDATE OF customer_phone, customer_name, status, total_amount
ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.sync_order_customer();

-- ==============================================================================
-- SECTION 6: FINANCIAL & REPORTING VIEWS
-- ==============================================================================

DROP VIEW IF EXISTS public.monthly_shop_sales CASCADE;
DROP VIEW IF EXISTS public.daily_shop_sales CASCADE;
DROP VIEW IF EXISTS public.daily_sales CASCADE;
DROP VIEW IF EXISTS public.view_bill_details CASCADE;

-- 1. Daily Sales Rollup View
CREATE VIEW public.daily_sales AS
SELECT 
    b.business_date AS sale_date,
    COUNT(DISTINCT b.id) AS total_bills,
    SUM(b.total_amount) AS total_revenue,
    SUM(COALESCE(b.cash_amount, 0)) AS cash_amount,
    SUM(COALESCE(b.upi_amount, 0)) AS upi_amount,
    SUM(COALESCE(b.cash_amount, 0) + COALESCE(b.upi_amount, 0)) AS total_collected,
    COUNT(DISTINCT CASE WHEN b.status = 'PAID' OR b.payment_status = 'PAID' THEN b.id END) AS paid_bills,
    COUNT(DISTINCT CASE WHEN b.status <> 'PAID' AND b.payment_status <> 'PAID' THEN b.id END) AS unpaid_bills
FROM public.bills b
WHERE b.status NOT IN ('CANCELLED', 'VOID_PENDING', 'REFUNDED')
GROUP BY b.business_date;

-- 2. Daily Shop-Wise Sales Breakdown
CREATE VIEW public.daily_shop_sales AS
WITH valid_bills AS (
    SELECT 
        b.id AS bill_id,
        b.business_date AS sale_date,
        b.subtotal AS bill_subtotal,
        COALESCE(b.discount, 0) AS bill_discount,
        COALESCE(b.cash_amount, 0) AS bill_cash,
        COALESCE(b.upi_amount, 0) AS bill_upi
    FROM public.bills b
    WHERE b.status NOT IN ('CANCELLED', 'VOID_PENDING', 'REFUNDED')
),
shop_bill_breakdown AS (
    SELECT 
        vb.sale_date,
        vb.bill_id,
        bi.shop_id,
        s.name AS shop_name,
        s.code AS shop_code,
        s.display_order,
        SUM(bi.quantity) AS shop_items,
        SUM(bi.subtotal) AS shop_subtotal,
        CASE 
            WHEN vb.bill_subtotal > 0 THEN 
                SUM(bi.subtotal) - ((SUM(bi.subtotal) / vb.bill_subtotal) * vb.bill_discount)
            ELSE SUM(bi.subtotal)
        END AS shop_net_revenue,
        CASE 
            WHEN vb.bill_subtotal > 0 THEN (SUM(bi.subtotal) / vb.bill_subtotal) * vb.bill_cash
            ELSE 0 
        END AS shop_cash,
        CASE 
            WHEN vb.bill_subtotal > 0 THEN (SUM(bi.subtotal) / vb.bill_subtotal) * vb.bill_upi
            ELSE 0 
        END AS shop_upi
    FROM valid_bills vb
    JOIN public.bill_items bi ON bi.bill_id = vb.bill_id
    JOIN public.shops s ON s.id = bi.shop_id
    GROUP BY vb.sale_date, vb.bill_id, vb.bill_subtotal, vb.bill_discount, vb.bill_cash, vb.bill_upi, bi.shop_id, s.name, s.code, s.display_order
)
SELECT 
    sbb.sale_date,
    sbb.shop_id,
    sbb.shop_name,
    sbb.shop_code,
    sbb.display_order,
    COUNT(DISTINCT sbb.bill_id) AS bill_count,
    SUM(sbb.shop_items) AS total_items_sold,
    ROUND(SUM(sbb.shop_net_revenue), 2) AS total_revenue,
    ROUND(SUM(sbb.shop_cash), 2) AS cash_amount,
    ROUND(SUM(sbb.shop_upi), 2) AS upi_amount,
    0.00::numeric AS card_amount,
    0.00::numeric AS other_amount
FROM shop_bill_breakdown sbb
GROUP BY sbb.sale_date, sbb.shop_id, sbb.shop_name, sbb.shop_code, sbb.display_order;

-- 3. Monthly Shop-Wise Sales
CREATE VIEW public.monthly_shop_sales AS
SELECT 
    to_char(sale_date, 'YYYY-MM') AS sale_month,
    shop_id,
    shop_name,
    shop_code,
    display_order,
    COUNT(DISTINCT sale_date) AS active_days,
    SUM(bill_count) AS total_bills,
    SUM(total_items_sold) AS total_items_sold,
    ROUND(SUM(total_revenue), 2) AS total_revenue,
    ROUND(SUM(cash_amount), 2) AS cash_amount,
    ROUND(SUM(upi_amount), 2) AS upi_amount,
    ROUND(SUM(card_amount), 2) AS card_amount,
    ROUND(SUM(other_amount), 2) AS other_amount
FROM public.daily_shop_sales
GROUP BY to_char(sale_date, 'YYYY-MM'), shop_id, shop_name, shop_code, display_order;

-- 4. View Bill Details (Unified Order & Bill Info)
CREATE VIEW public.view_bill_details AS
SELECT 
    b.id AS bill_id,
    b.id,
    b.bill_number,
    b.created_at AS bill_time,
    b.created_at,
    b.printed_at,
    b.updated_at,
    b.current_version,
    b.status,
    b.payment_status,
    b.payment_method,
    b.subtotal,
    b.discount,
    b.tax,
    b.total_amount,
    b.paid_amount,
    b.cash_amount,
    b.upi_amount,
    o.id AS order_id,
    o.order_number,
    o.order_type,
    o.customer_name,
    o.customer_phone,
    o.delivery_address,
    o.delivery_notes
FROM public.bills b
LEFT JOIN public.orders o ON o.id = b.order_id;

-- ==============================================================================
-- SECTION 7: ROW LEVEL SECURITY & REALTIME PUBLICATIONS
-- ==============================================================================

-- Enable RLS on all tables
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shops ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dining_tables ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bill_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.void_refund_requests ENABLE ROW LEVEL SECURITY;

-- Permissive POS Policies (Allows full operational access for staff tablets & dashboards)
CREATE POLICY "Allow public all profiles" ON public.profiles FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all shops" ON public.shops FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all products" ON public.products FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all dining_tables" ON public.dining_tables FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all orders" ON public.orders FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all order_items" ON public.order_items FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all bills" ON public.bills FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all bill_items" ON public.bill_items FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all customers" ON public.customers FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "Allow public all void_refund_requests" ON public.void_refund_requests FOR ALL USING (true) WITH CHECK (true);

-- Grant View Permissions
GRANT SELECT ON public.daily_sales TO anon, authenticated, service_role;
GRANT SELECT ON public.daily_shop_sales TO anon, authenticated, service_role;
GRANT SELECT ON public.monthly_shop_sales TO anon, authenticated, service_role;
GRANT SELECT ON public.view_bill_details TO anon, authenticated, service_role;

-- Enable Realtime Publication for Live POS Sync
DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
EXCEPTION WHEN others THEN null;
END $$;

DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.order_items;
EXCEPTION WHEN others THEN null;
END $$;

DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.bills;
EXCEPTION WHEN others THEN null;
END $$;

DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dining_tables;
EXCEPTION WHEN others THEN null;
END $$;

-- ==============================================================================
-- SECTION 8: INITIAL SEED DATA
-- ==============================================================================

-- 1. Insert 4 Active Stalls / Shops
INSERT INTO public.shops (id, name, code, description, status, display_order)
VALUES 
    ('11111111-1111-1111-1111-111111111101', 'Thejaj', 'THEJAJ', 'Authentic Shawarma & Shawaya Specialists', 'ACTIVE', 1),
    ('11111111-1111-1111-1111-111111111102', 'Fruvia', 'FRUVIA', 'Fresh Juices, Coolers & Thick Shakes', 'ACTIVE', 2),
    ('11111111-1111-1111-1111-111111111103', 'Chai Latte', 'CHAI-LATTE', 'Freshly Brewed Tea, Coffee & Hot Evening Snacks', 'ACTIVE', 3),
    ('11111111-1111-1111-1111-111111111104', 'Smoochos', 'SMOOCHOS', 'Kunafa Bowls, Flavour Storm Cakes, Signature Desserts & Milk Specials', 'ACTIVE', 4)
ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    code = EXCLUDED.code,
    description = EXCLUDED.description,
    status = EXCLUDED.status,
    display_order = EXCLUDED.display_order;

-- 2. Insert 10 Initial Dining Tables
INSERT INTO public.dining_tables (table_number, table_name, capacity, status, is_active)
VALUES
    (1, 'Table 1', 2, 'AVAILABLE', true),
    (2, 'Table 2', 4, 'AVAILABLE', true),
    (3, 'Table 3', 4, 'AVAILABLE', true),
    (4, 'Table 4', 6, 'AVAILABLE', true),
    (5, 'Table 5', 2, 'AVAILABLE', true),
    (6, 'Table 6', 4, 'AVAILABLE', true),
    (7, 'Table 7', 4, 'AVAILABLE', true),
    (8, 'Table 8', 6, 'AVAILABLE', true),
    (9, 'Table 9', 2, 'AVAILABLE', true),
    (10, 'Table 10', 8, 'AVAILABLE', true)
ON CONFLICT (table_number) DO NOTHING;

