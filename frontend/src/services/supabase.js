import { createClient } from "@supabase/supabase-js";

const staticSite = import.meta.env.VITE_DATA_API === "supabase";
const defaultUrl = staticSite ? undefined : "https://lfatskduuzwdqoomtphh.supabase.co";
const defaultKey = staticSite ? undefined : "sb_publishable_glIqqTFNY8hDXl_3qaEOFQ_BWX8QU8T";

export const supabase = createClient(
  import.meta.env.VITE_SUPABASE_URL || defaultUrl,
  import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY || defaultKey,
);
