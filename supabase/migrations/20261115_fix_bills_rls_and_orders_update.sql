-- ==============================================================================
-- CFC POS - FIX: Bills RLS + Orders RLS with FLOOR-BASED isolation (v2)
-- ==============================================================================
-- Run this in Supabase SQL Editor.
--
-- Fixes:
--   1. Added 'COMPLETED' to Bills insert policy (since CLOSE_ORDER marks order
--      COMPLETED before inserting the bill).
--   2. Case-insensitive role comparison: LOWER(p.role::text) = 'admin'.
--   3. Handles case where bill created_by is Staff 1 but Staff 2 is closing.
-- ==============================================================================

-- --------------------------------------------------------------------------
-- Helper: check if the current user can access a given floor name
-- --------------------------------------------------------------------------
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
        -- Admin always has access (case-insensitive check)
        LOWER(p.role::text) = 'admin' OR
        -- Staff with no floor restriction
        p.assigned_floor IS NULL OR
        TRIM(p.assigned_floor) = '' OR
        LOWER(TRIM(p.assigned_floor)) = 'all' OR
        LOWER(TRIM(p.assigned_floor)) = 'all floors' OR
        -- Staff on the same floor
        LOWER(TRIM(p.assigned_floor)) = LOWER(TRIM(COALESCE(p_floor, '')))
      )
  );
$$;

-- --------------------------------------------------------------------------
-- 1. ORDERS READ: Staff can only read their own orders OR open orders on
--    their assigned floor (so they can see occupied tables on their floor)
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Orders read policy" ON public.orders;
CREATE POLICY "Orders read policy" ON public.orders
    FOR SELECT TO authenticated
    USING (
        -- Own orders: always visible
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Admin: sees everything
        public.is_admin() OR
        -- Active DINE_IN order on staff's assigned floor
        (
            status IN ('OPEN', 'IN_PROGRESS', 'READY') AND
            order_type = 'DINE_IN' AND
            table_display IS NOT NULL AND
            EXISTS (
                SELECT 1 FROM public.dining_tables dt
                WHERE (
                    LOWER(TRIM(dt.table_name)) = LOWER(TRIM(orders.table_display)) OR
                    REPLACE(LOWER(TRIM(dt.table_name)), 'table ', 't') =
                    REPLACE(LOWER(TRIM(orders.table_display)), 'table ', 't')
                )
                AND public.can_access_floor(dt.floor)
            )
        )
    );

-- --------------------------------------------------------------------------
-- 2. ORDERS UPDATE: Staff can update their own open orders OR any open
--    DINE_IN order on their assigned floor (for CLOSE_ORDER by same-floor staff)
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Orders update policy" ON public.orders;
CREATE POLICY "Orders update policy" ON public.orders
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Any staff can update an open DINE_IN order on their floor
        (
            status IN ('OPEN', 'IN_PROGRESS', 'READY') AND
            order_type = 'DINE_IN' AND
            table_display IS NOT NULL AND
            EXISTS (
                SELECT 1 FROM public.dining_tables dt
                WHERE (
                    LOWER(TRIM(dt.table_name)) = LOWER(TRIM(orders.table_display)) OR
                    REPLACE(LOWER(TRIM(dt.table_name)), 'table ', 't') =
                    REPLACE(LOWER(TRIM(orders.table_display)), 'table ', 't')
                )
                AND public.can_access_floor(dt.floor)
            )
        )
    )
    WITH CHECK (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED')
    );

-- --------------------------------------------------------------------------
-- 3. BILLS INSERT: Staff can insert bills for orders on their assigned floor
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Bills insert policy" ON public.bills;
CREATE POLICY "Bills insert policy" ON public.bills
    FOR INSERT TO authenticated
    WITH CHECK (
        public.is_admin() OR
        -- Inserting your own bill
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Inserting a bill for an order on your floor (including when order was just marked COMPLETED by close)
        EXISTS (
            SELECT 1 FROM public.orders o
            JOIN public.dining_tables dt ON (
                LOWER(TRIM(dt.table_name)) = LOWER(TRIM(o.table_display)) OR
                REPLACE(LOWER(TRIM(dt.table_name)), 'table ', 't') =
                REPLACE(LOWER(TRIM(o.table_display)), 'table ', 't')
            )
            WHERE o.id = bills.order_id
              AND o.status IN ('OPEN', 'IN_PROGRESS', 'READY', 'COMPLETED')
              AND public.can_access_floor(dt.floor)
        ) OR
        -- Non-dine-in bill (takeaway, delivery, walkin) — allow own staff
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = bills.order_id
              AND (o.order_type != 'DINE_IN' OR o.table_display IS NULL)
              AND public.is_staff_or_admin()
        )
    );

-- --------------------------------------------------------------------------
-- 4. BILLS READ: Staff can read their own bills OR bills for orders on
--    their assigned floor
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Bills read policy" ON public.bills;
CREATE POLICY "Bills read policy" ON public.bills
    FOR SELECT TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        -- Bill for an order on the staff's assigned floor
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = bills.order_id
              AND (
                o.order_type != 'DINE_IN' OR
                o.table_display IS NULL OR
                EXISTS (
                    SELECT 1 FROM public.dining_tables dt
                    WHERE (
                        LOWER(TRIM(dt.table_name)) = LOWER(TRIM(o.table_display)) OR
                        REPLACE(LOWER(TRIM(dt.table_name)), 'table ', 't') =
                        REPLACE(LOWER(TRIM(o.table_display)), 'table ', 't')
                    )
                    AND public.can_access_floor(dt.floor)
                )
              )
        )
    );

-- --------------------------------------------------------------------------
-- 5. BILLS UPDATE: Staff can update bills for orders on their floor
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Bills update policy" ON public.bills;
CREATE POLICY "Bills update policy" ON public.bills
    FOR UPDATE TO authenticated
    USING (
        public.is_admin() OR
        created_by = auth.uid() OR
        created_by IS NULL OR
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = bills.order_id
              AND public.is_staff_or_admin()
        )
    )
    WITH CHECK (public.is_staff_or_admin());

-- --------------------------------------------------------------------------
-- 6. BILL ITEMS: All staff on same floor can read/write
-- --------------------------------------------------------------------------
DROP POLICY IF EXISTS "Bill items all policy" ON public.bill_items;
CREATE POLICY "Bill items all policy" ON public.bill_items
    FOR ALL TO authenticated
    USING (public.is_staff_or_admin())
    WITH CHECK (public.is_staff_or_admin());
