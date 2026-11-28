-- ==============================================================================
-- CFC POS - Migration: Security Hardening & Immutable Settled Bills (RLS)
-- Date: 2026-11-26
-- Description:
--   1. Protects profiles table: Only verified administrators can insert, update,
--      or modify user roles and allowed sections.
--   2. Protects bills table: Enforces immutability on settled bills (status = 'PAID'),
--      preventing cashiers or modified clients from altering past closed sales.
--   3. Forbids DELETE on bills entirely for non-admin accounts.
-- ==============================================================================

-- --------------------------------------------------------------------------
-- 1. PROFILES SECURITY
-- --------------------------------------------------------------------------
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- Allow all authenticated users to read profiles (needed for staff name displays)
DROP POLICY IF EXISTS "Allow authenticated read profiles" ON public.profiles;
DROP POLICY IF EXISTS "Profiles read policy" ON public.profiles;
CREATE POLICY "Profiles read policy" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = auth.uid() OR public.is_admin());

-- Strictly restrict profile modifications to Admins
DROP POLICY IF EXISTS "Admins can update profiles" ON public.profiles;
DROP POLICY IF EXISTS "Profiles admin all policy" ON public.profiles;
CREATE POLICY "Profiles admin all policy" ON public.profiles
    FOR ALL TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- --------------------------------------------------------------------------
-- 2. BILLS SECURITY (Immutability on Settled Bills & Deletion Protection)
-- --------------------------------------------------------------------------
ALTER TABLE public.bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bill_items ENABLE ROW LEVEL SECURITY;

-- Allow staff to insert bills for orders on their floor or general orders
DROP POLICY IF EXISTS "Bills insert policy" ON public.bills;
DROP POLICY IF EXISTS "Staff can insert bills" ON public.bills;
CREATE POLICY "Bills insert policy" ON public.bills
    FOR INSERT TO authenticated
    WITH CHECK (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        public.is_staff_or_admin()
    );

-- Allow reading bills
DROP POLICY IF EXISTS "Bills read policy" ON public.bills;
DROP POLICY IF EXISTS "Staff can read bills" ON public.bills;
CREATE POLICY "Bills read policy" ON public.bills
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        public.is_staff_or_admin()
    );

-- Allow UPDATE on bills ONLY if the bill is not yet settled (status != 'PAID'),
-- or if the user is an Administrator
DROP POLICY IF EXISTS "Bills update policy" ON public.bills;
DROP POLICY IF EXISTS "Prevent editing settled bills" ON public.bills;
CREATE POLICY "Bills update policy" ON public.bills
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        (public.is_staff_or_admin() AND status != 'PAID')
    )
    WITH CHECK (
        public.is_admin() OR
        (public.is_staff_or_admin() AND status != 'PAID')
    );

-- Forbid DELETE on bills completely for non-admins (Auditable historical records)
DROP POLICY IF EXISTS "No deleting bills" ON public.bills;
CREATE POLICY "No deleting bills" ON public.bills
    FOR DELETE TO authenticated
    USING (public.is_admin());

-- Protect bill items
DROP POLICY IF EXISTS "Bill items all policy" ON public.bill_items;
DROP POLICY IF EXISTS "Staff can manage bill items" ON public.bill_items;
CREATE POLICY "Bill items all policy" ON public.bill_items
    FOR ALL TO authenticated
    USING (public.is_staff_or_admin())
    WITH CHECK (public.is_staff_or_admin());
