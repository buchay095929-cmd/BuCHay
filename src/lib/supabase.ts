import { createClient } from "@supabase/supabase-js";

const url = (import.meta.env.VITE_SUPABASE_URL as string | undefined)?.trim();
const anonKey = (import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined)?.trim();

let validUrl = false;
if (url) {
  try {
    const parsed = new URL(url);
    validUrl = (parsed.protocol === "https:" || parsed.protocol === "http:");
  } catch {
    validUrl = false;
  }
}
const validAnonKey = Boolean(anonKey && anonKey !== "your-public-anon-key" && anonKey.length >= 20);

export const isSupabaseConfigured = validUrl && validAnonKey;
export const supabase = isSupabaseConfigured
  ? createClient(url!, anonKey!, {
      auth: { autoRefreshToken: true, persistSession: true, detectSessionInUrl: true }
    })
  : null;
