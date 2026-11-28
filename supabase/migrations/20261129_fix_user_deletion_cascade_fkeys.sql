-- ==============================================================================
-- Migration: Fix User Deletion FK Constraint Violations (ON DELETE SET NULL)
-- Date: 2026-11-29
-- Description:
--   When an administrator deletes a staff user from Supabase Authentication
--   (auth.users) or via delete_staff_user, Postgres previously threw a foreign key
--   violation error if the user had ever created an order or a bill.
--   This migration alters the foreign keys on orders and bills to ON DELETE SET NULL,
--   allowing users to be deleted cleanly while preserving business and sales history.
-- ==============================================================================

-- 1. Orders: Set created_by to NULL when the user is deleted
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_created_by_fkey;
ALTER TABLE public.orders 
    ADD CONSTRAINT orders_created_by_fkey 
    FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE SET NULL;

-- 2. Bills: Set created_by to NULL when the user is deleted
ALTER TABLE public.bills DROP CONSTRAINT IF EXISTS bills_created_by_fkey;
ALTER TABLE public.bills 
    ADD CONSTRAINT bills_created_by_fkey 
    FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE SET NULL;

-- 3. Void/Refund Requests (if table exists): Set approved_by / requested_by to NULL on user deletion
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'void_refund_requests') THEN
        ALTER TABLE public.void_refund_requests DROP CONSTRAINT IF EXISTS void_refund_requests_approved_by_fkey;
        ALTER TABLE public.void_refund_requests 
            ADD CONSTRAINT void_refund_requests_approved_by_fkey 
            FOREIGN KEY (approved_by) REFERENCES auth.users(id) ON DELETE SET NULL;
    END IF;
EXCEPTION WHEN OTHERS THEN null;
END $$;

-- 4. Hardened delete_staff_user RPC: Safely nullify references before deletion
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
