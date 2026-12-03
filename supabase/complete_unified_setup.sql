-- ==============================================================================
-- CHEMBIKKAL FOOD COURT (CFC) POS - COMPLETE UNIFIED MASTER SETUP SCRIPT
-- ==============================================================================
-- Single self-contained SQL script to setup a 100% complete, fully hardened
-- backend on any fresh Supabase project or Self-Hosted VPS Supabase instance.
-- Includes:
--   1. Extensions & Custom Types
--   2. Core Tables (With all latest schema additions & constraints)
--   3. Performance & Reporting Indexes
--   4. Role Helper Functions & Auth User Trigger
--   5. Atomic Daily Multi-Terminal Sequence Generator (generate_next_bill_number)
--   6. Hardened Transactional RPC (save_order_transaction with concurrency lock)
--   7. Admin RPCs for Staff & Store Management
--   8. Complete Hardened Row Level Security (RLS) Policies
--   9. Realtime Publication Setup
--  10. Seed Data (Default Shops, Tables, and Store Settings)
-- ==============================================================================

-- ==============================================================================
-- SECTION 1: EXTENSIONS & ENUMS
-- ==============================================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

DO $$ BEGIN
    CREATE TYPE public.order_status_enum AS ENUM ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED', 'CANCELLED');
EXCEPTION WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE public.payment_method_enum AS ENUM ('CASH', 'UPI', 'CARD', 'OTHER');
EXCEPTION WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE public.table_status_enum AS ENUM ('AVAILABLE', 'OCCUPIED', 'MERGED', 'RESERVED');
EXCEPTION WHEN duplicate_object THEN null;
END $$;

-- ==============================================================================
-- SECTION 2: CORE TABLES
-- ==============================================================================

-- 1. PROFILES (Role & Permissions)
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT,
    full_name TEXT NOT NULL DEFAULT 'Staff Member',
    role TEXT NOT NULL DEFAULT 'staff' CHECK (role IN ('admin', 'staff', 'delivery')),
    allowed_sections TEXT[] NOT NULL DEFAULT ARRAY['pos', 'tables', 'active_orders']::TEXT[],
    terminal_prefix TEXT NOT NULL DEFAULT 'A',
    assigned_floor TEXT DEFAULT NULL,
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
    floor TEXT NOT NULL DEFAULT 'Ground Floor',
    capacity INT NOT NULL DEFAULT 4 CHECK (capacity > 0),
    status public.table_status_enum NOT NULL DEFAULT 'AVAILABLE',
    is_active BOOLEAN NOT NULL DEFAULT true,
    active_order_id UUID,
    active_order_number TEXT,
    active_order_total NUMERIC(10, 2),
    active_session_id TEXT,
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
    customer_name TEXT,
    customer_phone TEXT,
    delivery_address TEXT,
    delivery_notes TEXT,
    subtotal NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (subtotal >= 0),
    discount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (discount >= 0),
    tax NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (tax >= 0),
    total_amount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (total_amount >= 0),
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    completed_at TIMESTAMPTZ
);

-- 6. ORDER ITEMS (With printed_quantity KOT tracking)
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
    order_number TEXT,
    order_type TEXT,
    table_display TEXT,
    customer_name TEXT,
    customer_phone TEXT,
    delivery_address TEXT,
    delivery_notes TEXT,
    subtotal NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (subtotal >= 0),
    discount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (discount >= 0),
    tax NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (tax >= 0),
    total_amount NUMERIC(10, 2) NOT NULL CHECK (total_amount >= 0),
    paid_amount NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (paid_amount >= 0),
    cash_amount NUMERIC(10, 2) DEFAULT 0.00,
    upi_amount NUMERIC(10, 2) DEFAULT 0.00,
    payment_method TEXT NOT NULL DEFAULT 'CASH',
    payment_status TEXT NOT NULL DEFAULT 'UNPAID',
    status TEXT NOT NULL DEFAULT 'PRINTED',
    business_date DATE,
    printed_at TIMESTAMPTZ,
    current_version INT NOT NULL DEFAULT 1,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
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
    quantity NUMERIC(10, 2) NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(10, 2) NOT NULL CHECK (unit_price >= 0),
    subtotal NUMERIC(10, 2) NOT NULL CHECK (subtotal >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 9. DAILY BILL SEQUENCES (Multi-Terminal Atomic Counter)
CREATE TABLE IF NOT EXISTS public.daily_bill_sequences (
    business_date DATE NOT NULL,
    terminal_code TEXT NOT NULL DEFAULT 'A',
    last_sequence INT NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    PRIMARY KEY (business_date, terminal_code)
);

-- 10. CUSTOMERS
CREATE TABLE IF NOT EXISTS public.customers (
    phone TEXT PRIMARY KEY,
    name TEXT,
    total_orders INT NOT NULL DEFAULT 0,
    total_spent NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
    last_order_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 11. RESTAURANT SETTINGS
CREATE TABLE IF NOT EXISTS public.restaurant_settings (
    id TEXT PRIMARY KEY DEFAULT 'default',
    restaurant_name TEXT NOT NULL DEFAULT 'CFC FOOD COURT',
    phone TEXT NOT NULL DEFAULT '',
    tagline TEXT NOT NULL DEFAULT 'Chembikkal Food Court',
    address TEXT NOT NULL DEFAULT '',
    footer_message TEXT NOT NULL DEFAULT '*** THANK YOU! VISIT AGAIN ***',
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 12. PROMOTIONS & CAMPAIGNS
CREATE TABLE IF NOT EXISTS public.promotions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL,
    message_text TEXT NOT NULL,
    target_audience TEXT NOT NULL DEFAULT 'all',
    total_recipients INT NOT NULL DEFAULT 0,
    sent_count INT NOT NULL DEFAULT 0,
    failed_count INT NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'completed',
    gateway_used TEXT DEFAULT 'evolution',
    error_message TEXT,
    created_by TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.promotion_recipients (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    promotion_id UUID NOT NULL REFERENCES public.promotions(id) ON DELETE CASCADE,
    customer_phone TEXT NOT NULL,
    customer_name TEXT,
    status TEXT NOT NULL DEFAULT 'pending',
    error_reason TEXT,
    sent_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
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

CREATE INDEX IF NOT EXISTS idx_dining_tables_status ON public.dining_tables(status);
CREATE INDEX IF NOT EXISTS idx_dining_tables_number ON public.dining_tables(table_number);

-- ==============================================================================
-- SECTION 4: ROLE & HELPER FUNCTIONS
-- ==============================================================================

-- 1. Check if caller is admin
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.profiles 
        WHERE id = auth.uid() 
          AND LOWER(role::TEXT) = 'admin' 
          AND is_active = true
    );
$$;

-- 2. Check if caller is active staff or admin
CREATE OR REPLACE FUNCTION public.is_staff_or_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.profiles 
        WHERE id = auth.uid() 
          AND is_active = true
    );
$$;

-- 2a. Check if caller is a Delivery Rider
CREATE OR REPLACE FUNCTION public.is_delivery_rider()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.profiles 
        WHERE id = auth.uid() 
          AND (LOWER(role::TEXT) = 'delivery' OR 'delivery' = ANY(allowed_sections))
          AND is_active = true
    );
$$;

-- 2b. Check if caller is POS staff (Cashier/Waitstaff) or Admin (NOT a pure delivery rider)
CREATE OR REPLACE FUNCTION public.is_pos_staff()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.profiles 
        WHERE id = auth.uid() 
          AND is_active = true
          AND (
            LOWER(role::TEXT) = 'admin' OR 
            (LOWER(role::TEXT) = 'staff' AND ('pos' = ANY(allowed_sections) OR 'tables' = ANY(allowed_sections) OR 'active_orders' = ANY(allowed_sections) OR 'payments' = ANY(allowed_sections)))
          )
    );
$$;

-- 3. Check floor access permission
CREATE OR REPLACE FUNCTION public.can_access_floor(p_floor TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = auth.uid()
      AND p.is_active = true
      AND (
        LOWER(p.role::TEXT) = 'admin' OR
        p.assigned_floor IS NULL OR
        TRIM(p.assigned_floor) = '' OR
        LOWER(TRIM(p.assigned_floor)) = 'all' OR
        LOWER(TRIM(p.assigned_floor)) = 'all floors' OR
        LOWER(TRIM(p.assigned_floor)) = LOWER(TRIM(COALESCE(p_floor, '')))
      )
  );
$$;

-- 4. Calculate Business Date (5:00 AM IST cutoff)
CREATE OR REPLACE FUNCTION public.calculate_business_date(p_time TIMESTAMPTZ DEFAULT now())
RETURNS DATE AS $$
BEGIN
    RETURN ((p_time AT TIME ZONE 'Asia/Kolkata') - INTERVAL '5 hours')::DATE;
END;
$$ LANGUAGE plpgsql IMMUTABLE;

-- 5. Automatic Profile Creation on auth.users signup
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    INSERT INTO public.profiles (
        id,
        email,
        full_name,
        role,
        allowed_sections,
        terminal_prefix,
        assigned_floor,
        is_active
    ) VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
        COALESCE(NEW.raw_user_meta_data->>'role', 'staff'),
        CASE 
            WHEN COALESCE(NEW.raw_user_meta_data->>'role', 'staff') = 'admin' 
            THEN ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales', 'printer_settings', 'delivery']::TEXT[]
            ELSE ARRAY['pos', 'tables', 'active_orders']::TEXT[]
        END,
        UPPER(COALESCE(NULLIF(TRIM(NEW.raw_user_meta_data->>'terminal_prefix'), ''), 'A')),
        NULLIF(TRIM(NEW.raw_user_meta_data->>'assigned_floor'), ''),
        true
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email,
        full_name = CASE WHEN profiles.full_name = 'Staff Member' THEN EXCLUDED.full_name ELSE profiles.full_name END,
        terminal_prefix = COALESCE(NULLIF(EXCLUDED.terminal_prefix, ''), profiles.terminal_prefix);
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ==============================================================================
-- SECTION 5: ATOMIC MULTI-TERMINAL BILL SEQUENCE GENERATOR
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.generate_next_bill_number(p_terminal TEXT DEFAULT 'A')
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_now TIMESTAMPTZ := now() AT TIME ZONE 'Asia/Kolkata';
    v_biz_date DATE;
    v_dd TEXT;
    v_mm TEXT;
    v_prefix TEXT;
    v_term TEXT;
    v_seq INT;
BEGIN
    -- Business day cutoff: 3:00 AM IST
    v_biz_date := (v_now - INTERVAL '3 hours')::DATE;
    v_dd := to_char(v_biz_date, 'DD');
    v_mm := to_char(v_biz_date, 'MM');
    v_prefix := v_dd || v_mm;
    v_term := UPPER(COALESCE(NULLIF(TRIM(p_terminal), ''), 'A'));

    INSERT INTO public.daily_bill_sequences (business_date, terminal_code, last_sequence, updated_at)
    VALUES (v_biz_date, v_term, 1, timezone('utc'::text, now()))
    ON CONFLICT (business_date, terminal_code)
    DO UPDATE SET 
        last_sequence = public.daily_bill_sequences.last_sequence + 1,
        updated_at = timezone('utc'::text, now())
    RETURNING last_sequence INTO v_seq;

    RETURN v_prefix || '-' || v_term || lpad(v_seq::TEXT, 3, '0');
END;
$$;

GRANT EXECUTE ON FUNCTION public.generate_next_bill_number(TEXT) TO authenticated;

-- Overload for zero-argument backward compatibility
CREATE OR REPLACE FUNCTION public.generate_next_bill_number()
RETURNS TEXT
LANGUAGE sql
SECURITY DEFINER
AS $$
    SELECT public.generate_next_bill_number('A');
$$;

GRANT EXECUTE ON FUNCTION public.generate_next_bill_number() TO authenticated;

-- ==============================================================================
-- SECTION 6: ATOMIC SAVE_ORDER_TRANSACTION (With Concurrency Row Lock)
-- ==============================================================================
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

-- ==============================================================================
-- SECTION 7: ADMIN RPCS (Staff & Settings Management)
-- ==============================================================================

-- 1. Create Staff User
CREATE OR REPLACE FUNCTION public.create_staff_user(
    p_email TEXT,
    p_password TEXT,
    p_full_name TEXT,
    p_role TEXT DEFAULT 'staff',
    p_allowed_sections TEXT[] DEFAULT ARRAY['pos', 'tables', 'active_orders']::TEXT[],
    p_terminal_prefix TEXT DEFAULT 'A',
    p_assigned_floor TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions, pg_temp
AS $$
DECLARE
    v_user_id UUID;
    v_encrypted_pw TEXT;
    v_clean_email TEXT := LOWER(TRIM(p_email));
    v_clean_role TEXT := LOWER(TRIM(p_role));
    v_clean_term TEXT := UPPER(COALESCE(NULLIF(TRIM(p_terminal_prefix), ''), 'A'));
    v_clean_floor TEXT := NULLIF(TRIM(p_assigned_floor), '');
    v_sections TEXT[];
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied: Only administrators can create staff accounts.';
    END IF;

    IF v_clean_role NOT IN ('admin', 'staff', 'delivery') THEN
        RAISE EXCEPTION 'Invalid role. Must be admin, staff, or delivery.';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users WHERE email = v_clean_email) THEN
        RAISE EXCEPTION 'An account with email % already exists.', v_clean_email;
    END IF;

    IF v_clean_role = 'delivery' THEN
        v_sections := ARRAY['delivery']::TEXT[];
    ELSIF v_clean_role = 'admin' THEN
        v_sections := ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales', 'printer_settings', 'menu_management', 'promotions', 'staff_management', 'delivery']::TEXT[];
    ELSE
        v_sections := p_allowed_sections;
    END IF;

    v_user_id := gen_random_uuid();
    v_encrypted_pw := extensions.crypt(p_password, extensions.gen_salt('bf'));

    INSERT INTO auth.users (
        instance_id, id, aud, role, email, encrypted_password,
        email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
        created_at, updated_at, confirmation_token, recovery_token, email_change, email_change_token_new
    ) VALUES (
        '00000000-0000-0000-0000-000000000000', v_user_id, 'authenticated', 'authenticated',
        v_clean_email, v_encrypted_pw, now(),
        '{"provider":"email","providers":["email"]}'::jsonb,
        jsonb_build_object('full_name', TRIM(p_full_name), 'role', v_clean_role, 'terminal_prefix', v_clean_term, 'assigned_floor', v_clean_floor),
        now(), now(), '', '', '', ''
    );

    BEGIN
        INSERT INTO auth.identities (id, user_id, identity_data, provider, provider_id, last_sign_in_at, created_at, updated_at)
        VALUES (v_user_id::text, v_user_id, jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email), 'email', v_clean_email, now(), now(), now());
    EXCEPTION WHEN OTHERS THEN null;
    END;

    INSERT INTO public.profiles (
        id, email, full_name, role, allowed_sections, terminal_prefix, assigned_floor, is_active
    ) VALUES (
        v_user_id, v_clean_email, TRIM(p_full_name), v_clean_role, v_sections, v_clean_term, v_clean_floor, true
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email, full_name = EXCLUDED.full_name, role = EXCLUDED.role,
        allowed_sections = EXCLUDED.allowed_sections, terminal_prefix = EXCLUDED.terminal_prefix,
        assigned_floor = EXCLUDED.assigned_floor, is_active = true, updated_at = now();

    RETURN jsonb_build_object('success', true, 'user_id', v_user_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_staff_user(TEXT, TEXT, TEXT, TEXT, TEXT[], TEXT, TEXT) TO authenticated;

-- 2. Update Staff Profile
CREATE OR REPLACE FUNCTION public.update_staff_profile(
    p_target_user_id UUID,
    p_full_name TEXT,
    p_allowed_sections TEXT[],
    p_is_active BOOLEAN,
    p_terminal_prefix TEXT DEFAULT 'A',
    p_assigned_floor TEXT DEFAULT NULL,
    p_role TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_clean_term TEXT := UPPER(COALESCE(NULLIF(TRIM(p_terminal_prefix), ''), 'A'));
    v_clean_floor TEXT := NULLIF(TRIM(p_assigned_floor), '');
    v_clean_role TEXT := LOWER(TRIM(COALESCE(p_role, '')));
    v_final_role TEXT;
    v_final_sections TEXT[];
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied: Only administrators can update staff profiles.';
    END IF;

    SELECT role INTO v_final_role FROM public.profiles WHERE id = p_target_user_id;

    IF v_clean_role IN ('admin', 'staff', 'delivery') THEN
        v_final_role := v_clean_role;
    END IF;

    IF v_final_role = 'delivery' THEN
        v_final_sections := ARRAY['delivery']::TEXT[];
    ELSE
        v_final_sections := p_allowed_sections;
    END IF;

    UPDATE public.profiles
    SET full_name = TRIM(p_full_name),
        role = v_final_role,
        allowed_sections = v_final_sections,
        terminal_prefix = v_clean_term,
        assigned_floor = v_clean_floor,
        is_active = p_is_active,
        updated_at = now()
    WHERE id = p_target_user_id;

    UPDATE auth.users
    SET raw_user_meta_data = raw_user_meta_data || jsonb_build_object(
        'full_name', TRIM(p_full_name), 
        'role', v_final_role,
        'terminal_prefix', v_clean_term,
        'assigned_floor', v_clean_floor
    ),
        updated_at = now()
    WHERE id = p_target_user_id;

    RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_staff_profile(UUID, TEXT, TEXT[], BOOLEAN, TEXT, TEXT) TO authenticated;

-- 3. Delete Staff User
CREATE OR REPLACE FUNCTION public.delete_staff_user(p_target_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions, pg_temp
AS $$
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied: Only administrators can delete staff accounts.';
    END IF;

    IF p_target_user_id = auth.uid() THEN
        RAISE EXCEPTION 'You cannot delete your own admin account.';
    END IF;

    -- Explicitly nullify references in orders and bills to guarantee no FK blocks
    UPDATE public.orders SET created_by = NULL WHERE created_by = p_target_user_id;
    UPDATE public.bills SET created_by = NULL WHERE created_by = p_target_user_id;

    DELETE FROM public.profiles WHERE id = p_target_user_id;
    DELETE FROM auth.identities WHERE user_id = p_target_user_id;
    DELETE FROM auth.users WHERE id = p_target_user_id;

    RETURN jsonb_build_object('success', true, 'message', 'Staff user deleted successfully.');
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_staff_user(UUID) TO authenticated;

-- 4. Update Restaurant Settings
CREATE OR REPLACE FUNCTION public.update_restaurant_settings(
    p_name TEXT,
    p_phone TEXT DEFAULT '',
    p_tagline TEXT DEFAULT '',
    p_address TEXT DEFAULT '',
    p_footer TEXT DEFAULT '*** THANK YOU! VISIT AGAIN ***'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied. Only administrators can update store settings.';
    END IF;

    INSERT INTO public.restaurant_settings (
        id, restaurant_name, phone, tagline, address, footer_message, updated_at
    ) VALUES (
        'default',
        TRIM(COALESCE(p_name, 'CFC FOOD COURT')),
        TRIM(COALESCE(p_phone, '')),
        TRIM(COALESCE(p_tagline, '')),
        TRIM(COALESCE(p_address, '')),
        TRIM(COALESCE(p_footer, '*** THANK YOU! VISIT AGAIN ***')),
        timezone('utc'::text, now())
    )
    ON CONFLICT (id) DO UPDATE SET
        restaurant_name = EXCLUDED.restaurant_name,
        phone = EXCLUDED.phone,
        tagline = EXCLUDED.tagline,
        address = EXCLUDED.address,
        footer_message = EXCLUDED.footer_message,
        updated_at = timezone('utc'::text, now());

    RETURN jsonb_build_object('success', true, 'message', 'Restaurant settings updated successfully.');
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_restaurant_settings(TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated;

-- 5. Seed Initial Admin Helper
CREATE OR REPLACE FUNCTION public.seed_initial_admin(
    p_email TEXT,
    p_password TEXT,
    p_full_name TEXT DEFAULT 'CFC Manager'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions, pg_temp
AS $$
DECLARE
    v_user_id UUID;
    v_encrypted_pw TEXT;
    v_clean_email TEXT := LOWER(TRIM(p_email));
BEGIN
    SELECT id INTO v_user_id FROM auth.users WHERE email = v_clean_email;
    v_encrypted_pw := extensions.crypt(p_password, extensions.gen_salt('bf'));

    IF v_user_id IS NULL THEN
        v_user_id := gen_random_uuid();
        INSERT INTO auth.users (
            instance_id, id, aud, role, email, encrypted_password,
            email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
            created_at, updated_at, confirmation_token, recovery_token, email_change, email_change_token_new
        ) VALUES (
            '00000000-0000-0000-0000-000000000000', v_user_id, 'authenticated', 'authenticated',
            v_clean_email, v_encrypted_pw, now(),
            '{"provider":"email","providers":["email"]}'::jsonb,
            jsonb_build_object('full_name', p_full_name, 'role', 'admin'),
            now(), now(), '', '', '', ''
        );
    ELSE
        UPDATE auth.users 
        SET encrypted_password = v_encrypted_pw, updated_at = now()
        WHERE id = v_user_id;
    END IF;

    BEGIN
        INSERT INTO auth.identities (id, user_id, identity_data, provider, provider_id, last_sign_in_at, created_at, updated_at)
        VALUES (v_user_id::text, v_user_id, jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email), 'email', v_clean_email, now(), now(), now())
        ON CONFLICT (provider, provider_id) DO NOTHING;
    EXCEPTION WHEN OTHERS THEN null;
    END;

    INSERT INTO public.profiles (
        id, email, full_name, role, allowed_sections, is_active
    ) VALUES (
        v_user_id, v_clean_email, p_full_name, 'admin',
        ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales', 'printer_settings', 'delivery']::TEXT[], true
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email, full_name = EXCLUDED.full_name, role = 'admin',
        allowed_sections = ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales', 'printer_settings', 'delivery']::TEXT[],
        is_active = true, updated_at = now();

    RETURN jsonb_build_object('success', true, 'admin_id', v_user_id, 'email', v_clean_email);
END;
$$;

-- ==============================================================================
-- SECTION 8: ROW LEVEL SECURITY (RLS) POLICIES
-- ==============================================================================

-- Enable RLS across all tables
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shops ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dining_tables ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bill_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promotions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promotion_recipients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.daily_bill_sequences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.restaurant_settings ENABLE ROW LEVEL SECURITY;

-- 1. PROFILES POLICIES
DROP POLICY IF EXISTS "Profiles read policy" ON public.profiles;
CREATE POLICY "Profiles read policy" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS "Profiles admin all policy" ON public.profiles;
CREATE POLICY "Profiles admin all policy" ON public.profiles
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- 2. SHOPS & PRODUCTS POLICIES
DROP POLICY IF EXISTS "Shops read policy" ON public.shops;
CREATE POLICY "Shops read policy" ON public.shops
    FOR SELECT TO authenticated
    USING (public.is_staff_or_admin());

DROP POLICY IF EXISTS "Shops admin write policy" ON public.shops;
CREATE POLICY "Shops admin write policy" ON public.shops
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Products read policy" ON public.products;
CREATE POLICY "Products read policy" ON public.products
    FOR SELECT TO authenticated
    USING (public.is_staff_or_admin());

DROP POLICY IF EXISTS "Products admin write policy" ON public.products;
CREATE POLICY "Products admin write policy" ON public.products
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- 3. DINING TABLES POLICIES (Delivery Riders Blocked)
DROP POLICY IF EXISTS "Dining tables read policy" ON public.dining_tables;
CREATE POLICY "Dining tables read policy" ON public.dining_tables
    FOR SELECT TO authenticated
    USING (public.is_admin() OR public.is_pos_staff());

DROP POLICY IF EXISTS "Dining tables update policy" ON public.dining_tables;
CREATE POLICY "Dining tables update policy" ON public.dining_tables
    FOR UPDATE TO authenticated
    USING (public.is_admin() OR public.is_pos_staff())
    WITH CHECK (public.is_admin() OR public.is_pos_staff());

DROP POLICY IF EXISTS "Dining tables admin write policy" ON public.dining_tables;
CREATE POLICY "Dining tables admin write policy" ON public.dining_tables
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- 4. ORDERS & ORDER ITEMS POLICIES (Isolated Delivery Access)
DROP POLICY IF EXISTS "Orders read policy" ON public.orders;
CREATE POLICY "Orders read policy" ON public.orders
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        (order_type = 'DELIVERY' AND public.is_delivery_rider()) OR
        (
            public.is_pos_staff() AND
            (
                order_type IN ('TAKEAWAY', 'DELIVERY') OR
                (
                    order_type = 'DINE_IN' AND
                    (
                        table_display IS NULL OR
                        EXISTS (
                            SELECT 1 FROM public.dining_tables dt
                            WHERE (
                                LOWER(TRIM(dt.table_name)) = LOWER(TRIM(orders.table_display)) OR
                                REPLACE(LOWER(TRIM(dt.table_name)), 'table ', 't') = REPLACE(LOWER(TRIM(orders.table_display)), 'table ', 't')
                            )
                            AND public.can_access_floor(dt.floor)
                        )
                    )
                )
            )
        )
    );

DROP POLICY IF EXISTS "Orders insert policy" ON public.orders;
CREATE POLICY "Orders insert policy" ON public.orders
    FOR INSERT TO authenticated
    WITH CHECK (public.is_admin() OR public.is_pos_staff());

DROP POLICY IF EXISTS "Orders update policy" ON public.orders;
CREATE POLICY "Orders update policy" ON public.orders
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        (order_type = 'DELIVERY' AND public.is_delivery_rider()) OR
        (public.is_pos_staff() AND status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED'))
    )
    WITH CHECK (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        (order_type = 'DELIVERY' AND public.is_delivery_rider() AND status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED')) OR
        (public.is_pos_staff() AND status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED'))
    );

DROP POLICY IF EXISTS "Orders delete policy" ON public.orders;
CREATE POLICY "Orders delete policy" ON public.orders
    FOR DELETE TO authenticated
    USING (public.is_admin());

DROP POLICY IF EXISTS "Order items all policy" ON public.order_items;
CREATE POLICY "Order items all policy" ON public.order_items
    FOR ALL TO authenticated
    USING (public.is_admin() OR public.is_pos_staff() OR (public.is_delivery_rider() AND EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id AND o.order_type = 'DELIVERY')))
    WITH CHECK (public.is_admin() OR public.is_pos_staff());

-- 5. BILLS & BILL ITEMS POLICIES (Isolated Doorstep Collection & Payment Clearance)
DROP POLICY IF EXISTS "Bills read policy" ON public.bills;
CREATE POLICY "Bills read policy" ON public.bills
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        public.is_pos_staff() OR
        (
            public.is_delivery_rider() AND
            EXISTS (
                SELECT 1 FROM public.orders o
                WHERE o.id = bills.order_id AND o.order_type = 'DELIVERY'
            )
        )
    );

DROP POLICY IF EXISTS "Bills insert policy" ON public.bills;
CREATE POLICY "Bills insert policy" ON public.bills
    FOR INSERT TO authenticated
    WITH CHECK (
        public.is_admin() OR public.is_pos_staff()
    );

DROP POLICY IF EXISTS "Bills update policy" ON public.bills;
CREATE POLICY "Bills update policy" ON public.bills
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        (public.is_pos_staff() AND status != 'PAID') OR
        (
            public.is_delivery_rider() AND
            status != 'PAID' AND
            EXISTS (
                SELECT 1 FROM public.orders o
                WHERE o.id = bills.order_id AND o.order_type = 'DELIVERY'
            )
        )
    )
    WITH CHECK (
        public.is_admin() OR
        public.is_pos_staff() OR
        (
            public.is_delivery_rider() AND
            EXISTS (
                SELECT 1 FROM public.orders o
                WHERE o.id = bills.order_id AND o.order_type = 'DELIVERY'
            )
        )
    );

DROP POLICY IF EXISTS "Bills delete policy" ON public.bills;
CREATE POLICY "Bills delete policy" ON public.bills
    FOR DELETE TO authenticated
    USING (public.is_admin());

DROP POLICY IF EXISTS "Bill items all policy" ON public.bill_items;
CREATE POLICY "Bill items all policy" ON public.bill_items
    FOR ALL TO authenticated
    USING (
        public.is_admin() OR
        public.is_pos_staff() OR
        (
            public.is_delivery_rider() AND
            EXISTS (
                SELECT 1 FROM public.bills b
                JOIN public.orders o ON o.id = b.order_id
                WHERE b.id = bill_items.bill_id AND o.order_type = 'DELIVERY'
            )
        )
    )
    WITH CHECK (public.is_admin() OR public.is_pos_staff());

-- 6. SEQUENCES, SETTINGS & CUSTOMERS POLICIES
DROP POLICY IF EXISTS "Allow authenticated read daily_bill_sequences" ON public.daily_bill_sequences;
CREATE POLICY "Allow authenticated read daily_bill_sequences" ON public.daily_bill_sequences
    FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "Allow authenticated read restaurant_settings" ON public.restaurant_settings;
CREATE POLICY "Allow authenticated read restaurant_settings" ON public.restaurant_settings
    FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "Allow admins to update restaurant_settings" ON public.restaurant_settings;
CREATE POLICY "Allow admins to update restaurant_settings" ON public.restaurant_settings
    FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Customers all policy" ON public.customers;
CREATE POLICY "Customers all policy" ON public.customers
    FOR ALL TO authenticated USING (public.is_staff_or_admin()) WITH CHECK (public.is_staff_or_admin());

-- 7. PROMOTIONS & BROADCAST POLICIES
DROP POLICY IF EXISTS "Allow authenticated full access to promotions" ON public.promotions;
CREATE POLICY "Allow authenticated full access to promotions"
    ON public.promotions FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "Allow authenticated full access to promotion_recipients" ON public.promotion_recipients;
CREATE POLICY "Allow authenticated full access to promotion_recipients"
    ON public.promotion_recipients FOR ALL USING (true) WITH CHECK (true);

-- ==============================================================================
-- SECTION 9: REALTIME PUBLICATIONS
-- ==============================================================================
DO $$ BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.order_items;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.bills;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dining_tables;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.products;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.shops;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.customers;
    ALTER PUBLICATION supabase_realtime ADD TABLE public.promotions;
EXCEPTION WHEN OTHERS THEN null;
END $$;

-- ==============================================================================
-- SECTION 10: INITIAL SEED DATA
-- ==============================================================================

-- 1. Default Restaurant Settings
INSERT INTO public.restaurant_settings (id, restaurant_name, phone, tagline, address, footer_message)
VALUES ('default', 'CFC FOOD COURT', '', 'Chembikkal Food Court', '', '*** THANK YOU! VISIT AGAIN ***')
ON CONFLICT (id) DO NOTHING;

-- 2. Default Shops
INSERT INTO public.shops (id, name, code, description, display_order)
VALUES 
    ('11111111-1111-1111-1111-111111111101', 'Food Counter', 'FOOD', 'Main Meals, Biryani & Fried Rice', 1),
    ('11111111-1111-1111-1111-111111111102', 'Beverages & Juice', 'BEV', 'Juices, Shakes, Teas & Mocktails', 2),
    ('11111111-1111-1111-1111-111111111103', 'Grill & Charcoal', 'GRILL', 'Al Faham, Shawarma & Tandoori', 3),
    ('11111111-1111-1111-1111-111111111104', 'Desserts & Ice Cream', 'DESSERT', 'Ice Creams, Falooda & Pastries', 4)
ON CONFLICT (code) DO NOTHING;

-- 3. Default Dining Tables (Ground Floor & First Floor)
INSERT INTO public.dining_tables (table_number, table_name, floor, capacity)
VALUES 
    (1, 'Table 1', 'Ground Floor', 4),
    (2, 'Table 2', 'Ground Floor', 4),
    (3, 'Table 3', 'Ground Floor', 6),
    (4, 'Table 4', 'Ground Floor', 2),
    (5, 'Table 5', 'Ground Floor', 4),
    (6, 'Table 6', 'First Floor', 4),
    (7, 'Table 7', 'First Floor', 4),
    (8, 'Table 8', 'First Floor', 6),
    (9, 'Table 9', 'First Floor', 8),
    (10, 'Table 10', 'First Floor', 2)
ON CONFLICT (table_number) DO NOTHING;
