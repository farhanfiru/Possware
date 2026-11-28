// Supabase Edge Function: send-whatsapp-promotion
// Powered by Meta WhatsApp Cloud API (Graph API v21.0) with fallback support.
// Strictly secret-driven: loads credentials securely from Edge Function Secrets.

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

interface Recipient {
  phone: string;
  name?: string;
}

interface RequestPayload {
  promotion_id?: string;
  title: string;
  message_template: string;
  recipients: Recipient[];
}

serve(async (req: Request) => {
  // 1. Handle CORS Preflight
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    // 2. Authenticate Caller JWT
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return new Response(JSON.stringify({ error: "Missing Authorization header" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const token = authHeader.replace("Bearer ", "");
    const { data: { user }, error: authError } = await supabase.auth.getUser(token);
    if (authError || !user) {
      return new Response(JSON.stringify({ error: "Unauthorized user token" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 3. Verify Admin Role
    const { data: profile } = await supabase
      .from("profiles")
      .select("role")
      .eq("id", user.id)
      .maybeSingle();

    if (!profile || profile.role !== "admin") {
      return new Response(
        JSON.stringify({ error: "Forbidden: Only administrators can broadcast promotions." }),
        { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // 4. Parse Payload
    const body: RequestPayload = await req.json();
    const { promotion_id, title, message_template, recipients } = body;

    if (!recipients || recipients.length === 0) {
      return new Response(
        JSON.stringify({ error: "No recipients provided for promotion broadcast." }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // 5. Read Credentials Strictly from Secrets
    // Primary: Meta WhatsApp Cloud API (Graph API)
    const metaPhoneNumberId = (Deno.env.get("META_WA_PHONE_NUMBER_ID") || "").trim();
    const metaAccessToken = (Deno.env.get("META_WA_ACCESS_TOKEN") || "").trim();
    const metaTemplateName = (Deno.env.get("META_WA_TEMPLATE_NAME") || "").trim();
    const metaLanguageCode = (Deno.env.get("META_WA_LANGUAGE_CODE") || "en").trim();

    // Fallbacks: Twilio or Generic Provider
    const twilioAccountSid = (Deno.env.get("TWILIO_ACCOUNT_SID") || "").trim();
    const twilioAuthToken = (Deno.env.get("TWILIO_AUTH_TOKEN") || "").trim();
    const twilioContentSid = (Deno.env.get("TWILIO_CONTENT_SID") || "").trim();
    const rawTwilioFrom = (Deno.env.get("TWILIO_WHATSAPP_NUMBER") || "").trim().replace(/[\s\-\(\)]/g, "");

    const genericApiUrl = (Deno.env.get("WHATSAPP_API_URL") || "").trim();
    const genericApiKey = (Deno.env.get("WHATSAPP_API_KEY") || "").trim();

    const isMetaConfigured = metaPhoneNumberId.length > 0 && metaAccessToken.length > 0;
    const isTwilioConfigured = twilioAccountSid.length > 0 && twilioAuthToken.length > 0 && rawTwilioFrom.length > 0;
    const isGenericConfigured = genericApiUrl.length > 0 && genericApiKey.length > 0;

    if (!isMetaConfigured && !isTwilioConfigured && !isGenericConfigured) {
      return new Response(
        JSON.stringify({
          error: "No WhatsApp credentials configured. Please set META_WA_PHONE_NUMBER_ID and META_WA_ACCESS_TOKEN in Edge Function Secrets.",
        }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const twilioFrom = rawTwilioFrom.startsWith("whatsapp:")
      ? rawTwilioFrom
      : `whatsapp:${rawTwilioFrom.startsWith("+") ? rawTwilioFrom : `+${rawTwilioFrom}`}`;

    let sentCount = 0;
    let failedCount = 0;
    const recipientLogs = [];

    // 6. Send in controlled batches
    const BATCH_SIZE = 10;
    for (let i = 0; i < recipients.length; i += BATCH_SIZE) {
      const batch = recipients.slice(i, i + BATCH_SIZE);

      await Promise.all(
        batch.map(async (r) => {
          const rawPhone = r.phone.replace(/[^0-9]/g, "");
          const formattedPhone = rawPhone.startsWith("91") ? rawPhone : `91${rawPhone}`;
          const customerName = r.name && r.name.trim().length > 0 ? r.name.trim() : "Guest";
          const personalizedText = message_template
            .replace(/{name}/gi, customerName)
            .replace(/{restaurant}/gi, "Chembikkal Food Court");

          let isSuccess = false;
          let errorMessage: string | null = null;

          if (isMetaConfigured) {
            // === DISPATCH VIA OFFICIAL META WHATSAPP CLOUD API (Graph API) ===
            try {
              const metaEndpoint = `https://graph.facebook.com/v21.0/${metaPhoneNumberId}/messages`;

              let metaPayload: Record<string, any>;

              if (metaTemplateName.length > 0) {
                // Pre-approved Meta Template format
                metaPayload = {
                  messaging_product: "whatsapp",
                  recipient_type: "individual",
                  to: formattedPhone,
                  type: "template",
                  template: {
                    name: metaTemplateName,
                    language: { code: metaLanguageCode },
                    components: [
                      {
                        type: "body",
                        parameters: [
                          { type: "text", text: customerName },
                          { type: "text", text: personalizedText },
                        ],
                      },
                    ],
                  },
                };
              } else {
                // Free-form direct WhatsApp message (for 24h window or approved text tier)
                metaPayload = {
                  messaging_product: "whatsapp",
                  recipient_type: "individual",
                  to: formattedPhone,
                  type: "text",
                  text: {
                    preview_url: false,
                    body: personalizedText,
                  },
                };
              }

              const response = await fetch(metaEndpoint, {
                method: "POST",
                headers: {
                  "Authorization": `Bearer ${metaAccessToken}`,
                  "Content-Type": "application/json",
                },
                body: JSON.stringify(metaPayload),
              });

              if (response.ok) {
                isSuccess = true;
              } else {
                const errText = await response.text();
                try {
                  const errJson = JSON.parse(errText);
                  const metaErr = errJson.error || errJson;
                  errorMessage = `Meta WhatsApp Error ${metaErr.code || response.status}: ${metaErr.message || errText}`;
                } catch {
                  errorMessage = `Meta WhatsApp HTTP ${response.status}: ${errText}`;
                }
              }
            } catch (err: any) {
              errorMessage = `Meta WhatsApp network error: ${err?.message || err}`;
            }
          } else if (isTwilioConfigured) {
            // === DISPATCH VIA TWILIO REST API (FALLBACK) ===
            try {
              const twilioEndpoint = `https://api.twilio.com/2010-04-01/Accounts/${twilioAccountSid}/Messages.json`;
              const authHeader = `Basic ${btoa(`${twilioAccountSid}:${twilioAuthToken}`)}`;

              const formData = new URLSearchParams();
              formData.append("From", twilioFrom);
              formData.append("To", `whatsapp:+${formattedPhone}`);

              if (twilioContentSid.length > 0) {
                formData.append("ContentSid", twilioContentSid);
                formData.append("ContentVariables", JSON.stringify({
                  "1": customerName,
                  "2": personalizedText,
                }));
              } else {
                formData.append("Body", personalizedText);
              }

              const response = await fetch(twilioEndpoint, {
                method: "POST",
                headers: {
                  "Authorization": authHeader,
                  "Content-Type": "application/x-www-form-urlencoded",
                },
                body: formData.toString(),
              });

              if (response.ok) {
                isSuccess = true;
              } else {
                const errText = await response.text();
                try {
                  const errJson = JSON.parse(errText);
                  errorMessage = `Twilio Error ${errJson.code || response.status}: ${errJson.message || errText}`;
                } catch {
                  errorMessage = `Twilio HTTP ${response.status}: ${errText}`;
                }
              }
            } catch (err: any) {
              errorMessage = `Twilio network failure: ${err?.message || err}`;
            }
          } else if (isGenericConfigured) {
            // === DISPATCH VIA GENERIC REST GATEWAY (FALLBACK) ===
            try {
              const response = await fetch(genericApiUrl, {
                method: "POST",
                headers: {
                  "Content-Type": "application/json",
                  "Authorization": `Bearer ${genericApiKey}`,
                  "x-api-key": genericApiKey,
                },
                body: JSON.stringify({
                  to: formattedPhone,
                  message: personalizedText,
                  name: customerName,
                  restaurant: "Chembikkal Food Court",
                }),
              });

              if (response.ok) {
                isSuccess = true;
              } else {
                const errText = await response.text();
                errorMessage = `Gateway Error HTTP ${response.status}: ${errText}`;
              }
            } catch (err: any) {
              errorMessage = `Gateway network error: ${err?.message || err}`;
            }
          }

          if (isSuccess) {
            sentCount++;
          } else {
            failedCount++;
          }

          recipientLogs.push({
            promotion_id: promotion_id ?? null,
            customer_phone: formattedPhone,
            customer_name: customerName,
            status: isSuccess ? "sent" : "failed",
            error_reason: errorMessage,
            sent_at: isSuccess ? new Date().toISOString() : null,
          });
        })
      );
    }

    // 7. Record logs in database
    if (promotion_id && recipientLogs.length > 0) {
      try {
        const validLogs = recipientLogs.map((l) => ({
          ...l,
          promotion_id,
        }));
        await supabase.from("promotion_recipients").insert(validLogs);

        // Update campaign summary stats
        await supabase
          .from("promotions")
          .update({
            sent_count: sentCount,
            failed_count: failedCount,
            status: failedCount === 0 ? "completed" : sentCount > 0 ? "partially_failed" : "failed",
            updated_at: new Date().toISOString(),
          })
          .eq("id", promotion_id);
      } catch (dbErr) {
        console.error("Database log write warning:", dbErr);
      }
    }

    return new Response(
      JSON.stringify({
        success: sentCount > 0,
        sent_count: sentCount,
        failed_count: failedCount,
        total_recipients: recipients.length,
        provider: isMetaConfigured ? "meta_cloud_api" : isTwilioConfigured ? "twilio" : "generic",
        message:
          sentCount === recipients.length
            ? `Successfully sent ${sentCount} WhatsApp promotion(s)!`
            : `Delivered ${sentCount} message(s), ${failedCount} failed. Check recipient logs.`,
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  } catch (err: any) {
    return new Response(
      JSON.stringify({ error: err?.message || "Internal server error during broadcast" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  }
});
