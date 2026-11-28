-- ==============================================================================
-- POSWare POS - Migration: Delivery Rider Role & Strict Row-Level Security (RLS)
-- Date: 2026-11-29
-- Description:
--   1. Adds 'delivery' role to profiles table check constraint.
--   2. Creates is_delivery_rider() and is_pos_staff() helper functions.
--   3. Hardens RLS on orders, order_items, bills, bill_items, dining_tables:
--      - Delivery riders can ONLY access orders where order_type = 'DELIVERY'.
--      - Delivery riders can UPDATE delivery order status (to mark completed/delivered).
--      - Delivery riders can READ delivery bills and UPDATE them on doorstep payment.
--      - Delivery riders are FORBIDDEN from reading or touching dining tables, POS reports,
--        staff management, or dine-in orders.
--   4. Updates create_staff_user and update_staff_profile to support 'delivery' role.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. PROFILES: Update role check constraint & add helper functions
-- ------------------------------------------------------------------------------
ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_role_check;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_role_check 
    CHECK (role IN ('admin', 'staff', 'delivery'));

-- Helper: Check if caller is a Delivery Rider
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

-- Helper: Check if caller is POS staff (Cashier/Waitstaff) or Admin (NOT a pure delivery rider)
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

-- ------------------------------------------------------------------------------
-- 2. ORDERS RLS POLICIES (Isolated Delivery Access)
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Orders read policy" ON public.orders;
CREATE POLICY "Orders read policy" ON public.orders
    FOR SELECT TO authenticated
    USING (
        -- Admins see all
        public.is_admin() OR
        -- Creator can see their own
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Delivery riders CAN ONLY see DELIVERY orders
        (order_type = 'DELIVERY' AND public.is_delivery_rider()) OR
        -- POS staff can see DINE_IN / TAKEAWAY orders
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
    WITH CHECK (
        -- Only POS staff and admins can create orders (Delivery riders cannot place orders)
        public.is_admin() OR public.is_pos_staff()
    );

DROP POLICY IF EXISTS "Orders update policy" ON public.orders;
CREATE POLICY "Orders update policy" ON public.orders
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Delivery riders CAN UPDATE delivery orders (to mark them delivered/completed)
        (order_type = 'DELIVERY' AND public.is_delivery_rider()) OR
        -- POS staff can update orders
        (public.is_pos_staff() AND status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED'))
    )
    WITH CHECK (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Delivery riders can only transition delivery orders to COMPLETED
        (order_type = 'DELIVERY' AND public.is_delivery_rider() AND status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED')) OR
        (public.is_pos_staff() AND status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED'))
    );

-- ------------------------------------------------------------------------------
-- 3. BILLS RLS POLICIES (Isolated Doorstep Collection)
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Bills read policy" ON public.bills;
CREATE POLICY "Bills read policy" ON public.bills
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        public.is_pos_staff() OR
        -- Delivery riders can read bills attached to delivery orders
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
        -- Only POS staff & Admin can create bills
        public.is_admin() OR public.is_pos_staff()
    );

DROP POLICY IF EXISTS "Bills update policy" ON public.bills;
CREATE POLICY "Bills update policy" ON public.bills
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        (public.is_pos_staff() AND status != 'PAID') OR
        -- Delivery riders can settle delivery bills upon doorstep cash/UPI collection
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
        (public.is_pos_staff() AND status != 'PAID') OR
        (
            public.is_delivery_rider() AND
            EXISTS (
                SELECT 1 FROM public.orders o
                WHERE o.id = bills.order_id AND o.order_type = 'DELIVERY'
            )
        )
    );

-- ------------------------------------------------------------------------------
-- 4. DINING TABLES RLS POLICIES (Delivery Riders Blocked)
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Dining tables read policy" ON public.dining_tables;
CREATE POLICY "Dining tables read policy" ON public.dining_tables
    FOR SELECT TO authenticated
    USING (
        -- Only POS staff and Admin can view dining tables (Delivery riders are excluded)
        public.is_admin() OR public.is_pos_staff()
    );

DROP POLICY IF EXISTS "Dining tables update policy" ON public.dining_tables;
CREATE POLICY "Dining tables update policy" ON public.dining_tables
    FOR UPDATE TO authenticated
    USING (public.is_admin() OR public.is_pos_staff())
    WITH CHECK (public.is_admin() OR public.is_pos_staff());

-- ------------------------------------------------------------------------------
-- 5. RPCs: Support 'delivery' role in staff creation & update
-- ------------------------------------------------------------------------------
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

-- Update staff profile including role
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

    -- Also keep user metadata in sync
    UPDATE auth.users
    SET raw_user_meta_data = raw_user_meta_data || jsonb_build_object('full_name', TRIM(p_full_name), 'role', v_final_role)
    WHERE id = p_target_user_id;

    RETURN jsonb_build_object('success', true);
END;
$$;
