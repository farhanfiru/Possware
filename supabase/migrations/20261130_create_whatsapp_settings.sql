-- Migration: 20261130_create_whatsapp_settings.sql
-- Description: Centralized WhatsApp gateway configuration and e-billing toggles with Realtime sync across staff terminals.

CREATE TABLE IF NOT EXISTS public.whatsapp_settings (
    id TEXT PRIMARY KEY DEFAULT 'default',
    gateway_provider TEXT NOT NULL DEFAULT 'evolution', -- 'evolution' | 'meta'
    evolution_api_url TEXT DEFAULT '',
    evolution_api_key TEXT DEFAULT '',
    evolution_instance_name TEXT DEFAULT '',
    meta_phone_number_id TEXT DEFAULT '',
    meta_access_token TEXT DEFAULT '',
    meta_template_name TEXT DEFAULT '',
    enable_billing_receipts BOOLEAN DEFAULT false,
    auto_send_billing_receipts BOOLEAN DEFAULT false,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_by TEXT
);

-- Enable Row Level Security
ALTER TABLE public.whatsapp_settings ENABLE ROW LEVEL SECURITY;

-- Allow all authenticated users (staff and cashiers) to read settings
DROP POLICY IF EXISTS "Allow authenticated users to read whatsapp_settings" ON public.whatsapp_settings;
CREATE POLICY "Allow authenticated users to read whatsapp_settings"
    ON public.whatsapp_settings FOR SELECT
    TO authenticated
    USING (true);

-- Allow only administrators to insert or update whatsapp_settings
DROP POLICY IF EXISTS "Allow admin to update whatsapp_settings" ON public.whatsapp_settings;
CREATE POLICY "Allow admin to update whatsapp_settings"
    ON public.whatsapp_settings FOR ALL
    TO authenticated
    USING (EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin'))
    WITH CHECK (EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin'));

-- Seed default configuration row
INSERT INTO public.whatsapp_settings (id, gateway_provider, enable_billing_receipts, auto_send_billing_receipts)
VALUES ('default', 'evolution', false, false)
ON CONFLICT (id) DO NOTHING;

-- Enable Realtime publication so changes instantly push to all active staff terminals
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables 
        WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'whatsapp_settings'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.whatsapp_settings;
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        -- Ignore if supabase_realtime publication is not configured or table already added
        NULL;
END $$;
