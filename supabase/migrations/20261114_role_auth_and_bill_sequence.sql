-- ==============================================================================
-- CFC FOOD COURT POS - ROLE-BASED AUTHENTICATION, RLS, & SUPABASE BILL NUMBERING
-- ==============================================================================
-- Run this script in the Supabase SQL Editor.
-- This migration:
--   1. Updates the `profiles` table to support 'admin' and 'staff' roles and custom allowed_sections.
--   2. Creates atomic daily bill sequence tracking & `generate_next_bill_number()` RPC.
--   3. Sets up an automated profile trigger on `auth.users` signup/creation.
--   4. Creates Admin RPCs for staff creation and management (without exposing service_role).
--   5. Implements strict Row Level Security (RLS) blocking anonymous access and enforcing role permissions.
--   6. Provides initial Admin user setup helper.
-- ==============================================================================

-- 1. EXTENSIONS
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA extensions;

-- 2. DAILY BILL SEQUENCES TABLE & ATOMIC MULTI-TERMINAL RPC
CREATE TABLE IF NOT EXISTS public.daily_bill_sequences (
    business_date DATE NOT NULL,
    terminal_code TEXT NOT NULL DEFAULT 'A',
    last_sequence INT NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    PRIMARY KEY (business_date, terminal_code)
);

-- Ensure terminal_code column and composite primary key exist safely
DO $$ BEGIN
    ALTER TABLE public.daily_bill_sequences ADD COLUMN IF NOT EXISTS terminal_code TEXT NOT NULL DEFAULT 'A';
    ALTER TABLE public.daily_bill_sequences DROP CONSTRAINT IF EXISTS daily_bill_sequences_pkey;
    ALTER TABLE public.daily_bill_sequences ADD PRIMARY KEY (business_date, terminal_code);
EXCEPTION WHEN OTHERS THEN
    NULL;
END $$;

ALTER TABLE public.daily_bill_sequences ENABLE ROW LEVEL SECURITY;

-- Allow authenticated users to execute sequence generation
DROP POLICY IF EXISTS "Allow authenticated read daily_bill_sequences" ON public.daily_bill_sequences;
CREATE POLICY "Allow authenticated read daily_bill_sequences"
ON public.daily_bill_sequences FOR SELECT
TO authenticated
USING (true);

-- Atomic Bill Number Generator Function (3:00 AM IST cutoff + Terminal Letter e.g. '1411-A001')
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
    -- Business day cutoff is 3:00 AM IST (orders between 00:00 and 02:59 belong to previous day)
    v_biz_date := (v_now - INTERVAL '3 hours')::DATE;
    v_dd := to_char(v_biz_date, 'DD');
    v_mm := to_char(v_biz_date, 'MM');
    v_prefix := v_dd || v_mm;
    v_term := UPPER(COALESCE(NULLIF(TRIM(p_terminal), ''), 'A'));

    -- Upsert atomic sequence counter per terminal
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

-- Overload for zero-argument calls backward compatibility
CREATE OR REPLACE FUNCTION public.generate_next_bill_number()
RETURNS TEXT
LANGUAGE sql
SECURITY DEFINER
AS $$
    SELECT public.generate_next_bill_number('A');
$$;

GRANT EXECUTE ON FUNCTION public.generate_next_bill_number() TO authenticated;

-- 3. PROFILES TABLE ENHANCEMENT
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT,
    full_name TEXT NOT NULL DEFAULT 'User',
    role TEXT NOT NULL DEFAULT 'staff' CHECK (role IN ('admin', 'staff')),
    allowed_sections TEXT[] NOT NULL DEFAULT ARRAY['pos', 'tables', 'active_orders']::TEXT[],
    terminal_prefix TEXT NOT NULL DEFAULT 'A',
    phone TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- Ensure all new columns exist safely
DO $$ BEGIN
    ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS email TEXT;
    ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS allowed_sections TEXT[] NOT NULL DEFAULT ARRAY['pos', 'tables', 'active_orders']::TEXT[];
    ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS terminal_prefix TEXT NOT NULL DEFAULT 'A';
    ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS assigned_floor TEXT DEFAULT NULL;
    ALTER TABLE public.dining_tables ADD COLUMN IF NOT EXISTS floor TEXT NOT NULL DEFAULT 'Ground Floor';
    ALTER TABLE public.order_items ADD COLUMN IF NOT EXISTS printed_quantity INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE public.profiles ALTER COLUMN role TYPE TEXT USING role::TEXT;
    ALTER TABLE public.profiles ALTER COLUMN role SET DEFAULT 'staff';
EXCEPTION
    WHEN OTHERS THEN null;
END $$;

-- Add created_by column defaults on bills and orders if not present
DO $$ BEGIN
    ALTER TABLE public.bills ALTER COLUMN created_by SET DEFAULT auth.uid();
    ALTER TABLE public.orders ALTER COLUMN created_by SET DEFAULT auth.uid();
EXCEPTION
    WHEN OTHERS THEN null;
END $$;

-- 4. SECURITY DEFINER HELPER FUNCTIONS
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.profiles 
        WHERE id = auth.uid() AND role = 'admin' AND is_active = true
    );
$$;

CREATE OR REPLACE FUNCTION public.is_staff_or_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.profiles 
        WHERE id = auth.uid() AND is_active = true
    );
$$;

-- 5. AUTOMATIC PROFILE CREATION TRIGGER ON AUTH.USERS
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
        is_active
    ) VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
        COALESCE(NEW.raw_user_meta_data->>'role', 'staff'),
        CASE 
            WHEN COALESCE(NEW.raw_user_meta_data->>'role', 'staff') = 'admin' 
            THEN ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales']::TEXT[]
            ELSE ARRAY['pos', 'tables', 'active_orders']::TEXT[]
        END,
        UPPER(COALESCE(NULLIF(TRIM(NEW.raw_user_meta_data->>'terminal_prefix'), ''), 'A')),
        true
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email,
        full_name = CASE WHEN profiles.full_name = 'User' THEN EXCLUDED.full_name ELSE profiles.full_name END,
        terminal_prefix = COALESCE(NULLIF(EXCLUDED.terminal_prefix, ''), profiles.terminal_prefix);
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- 6. ADMIN RPCS: CREATE, UPDATE & DELETE STAFF ACCOUNTS
DROP FUNCTION IF EXISTS public.create_staff_user(TEXT, TEXT, TEXT, TEXT, TEXT[], TEXT);
DROP FUNCTION IF EXISTS public.create_staff_user(TEXT, TEXT, TEXT, TEXT, TEXT[], TEXT, TEXT);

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
    v_clean_term TEXT := UPPER(COALESCE(NULLIF(TRIM(p_terminal_prefix), ''), 'A'));
    v_clean_floor TEXT := NULLIF(TRIM(p_assigned_floor), '');
BEGIN
    -- Verify caller is admin
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied: Only administrators can create staff accounts.';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users WHERE email = v_clean_email) THEN
        RAISE EXCEPTION 'An account with email % already exists.', v_clean_email;
    END IF;

    v_user_id := gen_random_uuid();

    -- Resilient password encryption across multiple pgcrypto schema configurations
    BEGIN
        v_encrypted_pw := extensions.crypt(p_password, extensions.gen_salt('bf'::text));
    EXCEPTION WHEN OTHERS THEN
        BEGIN
            v_encrypted_pw := crypt(p_password, gen_salt('bf'::text));
        EXCEPTION WHEN OTHERS THEN
            v_encrypted_pw := extensions.crypt(p_password, extensions.gen_salt('bf'));
        END;
    END;

    INSERT INTO auth.users (
        instance_id,
        id,
        aud,
        role,
        email,
        encrypted_password,
        email_confirmed_at,
        raw_app_meta_data,
        raw_user_meta_data,
        created_at,
        updated_at,
        confirmation_token,
        recovery_token,
        email_change,
        email_change_token_new
    ) VALUES (
        '00000000-0000-0000-0000-000000000000',
        v_user_id,
        'authenticated',
        'authenticated',
        v_clean_email,
        v_encrypted_pw,
        now(),
        '{"provider":"email","providers":["email"]}'::jsonb,
        jsonb_build_object(
            'full_name', TRIM(p_full_name), 
            'role', LOWER(TRIM(p_role)), 
            'terminal_prefix', v_clean_term,
            'assigned_floor', v_clean_floor
        ),
        now(),
        now(),
        '',
        '',
        '',
        ''
    );

    -- Insert corresponding auth.identities record required by GoTrue
    BEGIN
        INSERT INTO auth.identities (
            id,
            user_id,
            identity_data,
            provider,
            provider_id,
            last_sign_in_at,
            created_at,
            updated_at
        ) VALUES (
            v_user_id::text,
            v_user_id,
            jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email),
            'email',
            v_clean_email,
            now(),
            now(),
            now()
        );
    EXCEPTION WHEN OTHERS THEN
        BEGIN
            INSERT INTO auth.identities (
                id,
                user_id,
                identity_data,
                provider,
                last_sign_in_at,
                created_at,
                updated_at
            ) VALUES (
                v_user_id::text,
                v_user_id,
                jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email),
                'email',
                now(),
                now(),
                now()
            );
        EXCEPTION WHEN OTHERS THEN null;
        END;
    END;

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
        v_user_id,
        v_clean_email,
        TRIM(p_full_name),
        LOWER(TRIM(p_role)),
        p_allowed_sections,
        v_clean_term,
        v_clean_floor,
        true
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email,
        full_name = EXCLUDED.full_name,
        role = EXCLUDED.role,
        allowed_sections = EXCLUDED.allowed_sections,
        terminal_prefix = EXCLUDED.terminal_prefix,
        assigned_floor = EXCLUDED.assigned_floor,
        is_active = true,
        updated_at = now();

    RETURN jsonb_build_object('success', true, 'user_id', v_user_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_staff_user(TEXT, TEXT, TEXT, TEXT, TEXT[], TEXT, TEXT) TO authenticated;

-- Admin RPC: Update Staff Profile & Permissions
DROP FUNCTION IF EXISTS public.update_staff_profile(UUID, TEXT, TEXT[], BOOLEAN, TEXT);
DROP FUNCTION IF EXISTS public.update_staff_profile(UUID, TEXT, TEXT[], BOOLEAN, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.update_staff_profile(
    p_target_user_id UUID,
    p_full_name TEXT,
    p_allowed_sections TEXT[],
    p_is_active BOOLEAN,
    p_terminal_prefix TEXT DEFAULT 'A',
    p_assigned_floor TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_clean_term TEXT := UPPER(COALESCE(NULLIF(TRIM(p_terminal_prefix), ''), 'A'));
    v_clean_floor TEXT := NULLIF(TRIM(p_assigned_floor), '');
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied: Only administrators can update staff profiles.';
    END IF;

    UPDATE public.profiles
    SET full_name = TRIM(p_full_name),
        allowed_sections = p_allowed_sections,
        terminal_prefix = v_clean_term,
        assigned_floor = v_clean_floor,
        is_active = p_is_active,
        updated_at = now()
    WHERE id = p_target_user_id;

    UPDATE auth.users
    SET raw_user_meta_data = raw_user_meta_data || jsonb_build_object(
        'full_name', TRIM(p_full_name), 
        'terminal_prefix', v_clean_term,
        'assigned_floor', v_clean_floor
    ),
        updated_at = now()
    WHERE id = p_target_user_id;

    RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_staff_profile(UUID, TEXT, TEXT[], BOOLEAN, TEXT, TEXT) TO authenticated;

-- Admin RPC: Delete Staff User Permanently
CREATE OR REPLACE FUNCTION public.delete_staff_user(
    p_target_user_id UUID
)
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

    DELETE FROM public.profiles WHERE id = p_target_user_id;
    DELETE FROM auth.identities WHERE user_id = p_target_user_id;
    DELETE FROM auth.users WHERE id = p_target_user_id;

    RETURN jsonb_build_object('success', true, 'message', 'Staff user deleted successfully.');
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_staff_user(UUID) TO authenticated;

-- 7. ROW LEVEL SECURITY (RLS) POLICIES
-- First, drop any overly permissive policies that allow public/anon access
DO $$ 
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN 
        SELECT schemaname, tablename, policyname 
        FROM pg_policies 
        WHERE schemaname = 'public' AND policyname ILIKE '%public%'
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', pol.policyname, pol.schemaname, pol.tablename);
    END LOOP;
END $$;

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
DO $$ BEGIN
    ALTER TABLE public.bill_versions ENABLE ROW LEVEL SECURITY;
EXCEPTION WHEN OTHERS THEN null;
END $$;

-- --------------------------------------------------------------------------
-- PROFILES POLICIES
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Profiles read policy" ON public.profiles;
CREATE POLICY "Profiles read policy" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS "Profiles admin all policy" ON public.profiles;
CREATE POLICY "Profiles admin all policy" ON public.profiles
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- --------------------------------------------------------------------------
-- SHOPS & PRODUCTS POLICIES (Read for staff & admin; write for admin only)
-- --------------------------------------------------------------------------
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

-- --------------------------------------------------------------------------
-- DINING TABLES POLICIES (Staff and Admin can read and update table status)
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Dining tables read policy" ON public.dining_tables;
CREATE POLICY "Dining tables read policy" ON public.dining_tables
    FOR SELECT TO authenticated
    USING (public.is_staff_or_admin());

DROP POLICY IF EXISTS "Dining tables update policy" ON public.dining_tables;
CREATE POLICY "Dining tables update policy" ON public.dining_tables
    FOR UPDATE TO authenticated
    USING (public.is_staff_or_admin())
    WITH CHECK (public.is_staff_or_admin());

DROP POLICY IF EXISTS "Dining tables admin write policy" ON public.dining_tables;
CREATE POLICY "Dining tables admin write policy" ON public.dining_tables
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- --------------------------------------------------------------------------
-- ORDERS & ORDER ITEMS POLICIES (Staff only reads their own orders, Admin reads all)
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Orders read policy" ON public.orders;
CREATE POLICY "Orders read policy" ON public.orders
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR 
        created_by = auth.uid() OR
        created_by IS NULL
    );

DROP POLICY IF EXISTS "Orders insert policy" ON public.orders;
CREATE POLICY "Orders insert policy" ON public.orders
    FOR INSERT TO authenticated
    WITH CHECK (public.is_staff_or_admin());

DROP POLICY IF EXISTS "Orders update policy" ON public.orders;
CREATE POLICY "Orders update policy" ON public.orders
    FOR UPDATE TO authenticated
    USING (public.is_admin() OR created_by = auth.uid() OR created_by IS NULL)
    WITH CHECK (public.is_admin() OR created_by = auth.uid() OR created_by IS NULL);

DROP POLICY IF EXISTS "Orders delete policy" ON public.orders;
CREATE POLICY "Orders delete policy" ON public.orders
    FOR DELETE TO authenticated
    USING (public.is_admin());

DROP POLICY IF EXISTS "Order items all policy" ON public.order_items;
CREATE POLICY "Order items all policy" ON public.order_items
    FOR ALL TO authenticated
    USING (public.is_staff_or_admin())
    WITH CHECK (public.is_staff_or_admin());

-- --------------------------------------------------------------------------
-- BILLS & BILL ITEMS POLICIES (Staff only reads their own bills, Admin reads all)
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Bills read policy" ON public.bills;
CREATE POLICY "Bills read policy" ON public.bills
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR 
        created_by = auth.uid() OR
        created_by IS NULL
    );

DROP POLICY IF EXISTS "Bills insert policy" ON public.bills;
CREATE POLICY "Bills insert policy" ON public.bills
    FOR INSERT TO authenticated
    WITH CHECK (public.is_staff_or_admin());

DROP POLICY IF EXISTS "Bills update policy" ON public.bills;
CREATE POLICY "Bills update policy" ON public.bills
    FOR UPDATE TO authenticated
    USING (public.is_admin() OR created_by = auth.uid() OR created_by IS NULL)
    WITH CHECK (public.is_admin() OR created_by = auth.uid() OR created_by IS NULL);

DROP POLICY IF EXISTS "Bills delete policy" ON public.bills;
CREATE POLICY "Bills delete policy" ON public.bills
    FOR DELETE TO authenticated
    USING (public.is_admin());

DROP POLICY IF EXISTS "Bill items all policy" ON public.bill_items;
CREATE POLICY "Bill items all policy" ON public.bill_items
    FOR ALL TO authenticated
    USING (public.is_staff_or_admin())
    WITH CHECK (public.is_staff_or_admin());

-- Bill versions
DO $$ BEGIN
    DROP POLICY IF EXISTS "Bill versions all policy" ON public.bill_versions;
    CREATE POLICY "Bill versions all policy" ON public.bill_versions
        FOR ALL TO authenticated
        USING (public.is_staff_or_admin())
        WITH CHECK (public.is_staff_or_admin());
EXCEPTION WHEN OTHERS THEN null;
END $$;

-- --------------------------------------------------------------------------
-- CUSTOMERS POLICIES
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Customers all policy" ON public.customers;
CREATE POLICY "Customers all policy" ON public.customers
    FOR ALL TO authenticated
    USING (public.is_staff_or_admin())
    WITH CHECK (public.is_staff_or_admin());

-- --------------------------------------------------------------------------
-- REVOKE PUBLIC/ANON ACCESS FROM REPORTING VIEWS
-- --------------------------------------------------------------------------
DO $$ BEGIN
    REVOKE ALL ON public.daily_sales FROM anon;
    REVOKE ALL ON public.daily_shop_sales FROM anon;
    REVOKE ALL ON public.monthly_shop_sales FROM anon;
    REVOKE ALL ON public.view_bill_details FROM anon;

    GRANT SELECT ON public.daily_sales TO authenticated;
    GRANT SELECT ON public.daily_shop_sales TO authenticated;
    GRANT SELECT ON public.monthly_shop_sales TO authenticated;
    GRANT SELECT ON public.view_bill_details TO authenticated;
EXCEPTION WHEN OTHERS THEN null;
END $$;

-- ==============================================================================
-- 8. INITIAL ADMIN BOOTSTRAP HELPER (Run only once to seed admin user)
-- ==============================================================================
-- Replace 'admin@cfc.com' and 'Admin@123' with your preferred admin credentials:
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
            instance_id,
            id,
            aud,
            role,
            email,
            encrypted_password,
            email_confirmed_at,
            raw_app_meta_data,
            raw_user_meta_data,
            created_at,
            updated_at,
            confirmation_token,
            recovery_token,
            email_change,
            email_change_token_new
        ) VALUES (
            '00000000-0000-0000-0000-000000000000',
            v_user_id,
            'authenticated',
            'authenticated',
            v_clean_email,
            v_encrypted_pw,
            now(),
            '{"provider":"email","providers":["email"]}'::jsonb,
            jsonb_build_object('full_name', p_full_name, 'role', 'admin'),
            now(),
            now(),
            '',
            '',
            '',
            ''
        );
    ELSE
        UPDATE auth.users 
        SET encrypted_password = v_encrypted_pw,
            updated_at = now()
        WHERE id = v_user_id;
    END IF;

    -- Ensure matching identity in auth.identities
    BEGIN
        INSERT INTO auth.identities (
            id,
            user_id,
            identity_data,
            provider,
            provider_id,
            last_sign_in_at,
            created_at,
            updated_at
        ) VALUES (
            v_user_id::text,
            v_user_id,
            jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email),
            'email',
            v_clean_email,
            now(),
            now(),
            now()
        )
        ON CONFLICT (provider, provider_id) DO NOTHING;
    EXCEPTION WHEN OTHERS THEN
        BEGIN
            INSERT INTO auth.identities (
                id,
                user_id,
                identity_data,
                provider,
                last_sign_in_at,
                created_at,
                updated_at
            ) VALUES (
                v_user_id::text,
                v_user_id,
                jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email),
                'email',
                now(),
                now(),
                now()
            )
            ON CONFLICT (id) DO NOTHING;
        EXCEPTION WHEN OTHERS THEN null;
        END;
    END;

    INSERT INTO public.profiles (
        id,
        email,
        full_name,
        role,
        allowed_sections,
        is_active
    ) VALUES (
        v_user_id,
        v_clean_email,
        p_full_name,
        'admin',
        ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales', 'printer_settings', 'delivery']::TEXT[],
        true
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email,
        full_name = EXCLUDED.full_name,
        role = 'admin',
        allowed_sections = ARRAY['pos', 'tables', 'active_orders', 'payments', 'daily_sales', 'printer_settings', 'delivery']::TEXT[],
        is_active = true,
        updated_at = now();

    RETURN jsonb_build_object('success', true, 'admin_id', v_user_id, 'email', v_clean_email);
END;
$$;

-- Example: You can run: SELECT public.seed_initial_admin('admin@cfc.com', 'Admin@123', 'CFC Admin');

-- ==============================================================================
-- 9. RESTAURANT & BILL HEADER SETTINGS (CENTRALIZED FOR ALL TABLETS)
-- ==============================================================================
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

-- Seed initial row
INSERT INTO public.restaurant_settings (id, restaurant_name, phone, tagline, address, footer_message)
VALUES ('default', 'CFC FOOD COURT', '', 'Chembikkal Food Court', '', '*** THANK YOU! VISIT AGAIN ***')
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.restaurant_settings ENABLE ROW LEVEL SECURITY;

-- Allow all authenticated users (admin and staff tablets) to SELECT restaurant settings
DROP POLICY IF EXISTS "Allow authenticated read restaurant_settings" ON public.restaurant_settings;
CREATE POLICY "Allow authenticated read restaurant_settings"
ON public.restaurant_settings FOR SELECT
TO authenticated
USING (true);

-- Allow only admins to update restaurant settings
DROP POLICY IF EXISTS "Allow admins to update restaurant_settings" ON public.restaurant_settings;
CREATE POLICY "Allow admins to update restaurant_settings"
ON public.restaurant_settings FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

-- RPC to safely update restaurant settings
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

-- ==============================================================================
-- 15. ATOMIC ORDER SAVE WITH RUNNING KOT DELTA TRACKING (printed_quantity)
-- ==============================================================================
ALTER TABLE public.order_items 
ADD COLUMN IF NOT EXISTS printed_quantity NUMERIC(10, 2) NOT NULL DEFAULT 0;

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



