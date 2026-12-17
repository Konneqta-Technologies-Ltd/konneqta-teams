// c:/Users/HP/Desktop/konneqta-teams/lib/supabase/config.ts
export function getSupabaseConfig() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;

  if (!url || !key) {
    throw new Error('Supabase is not configured. Set NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY in .env.local.');
  }

  return { url, key };
}

// Cookie/storage isolation constants
export const TEAMS_AUTH_COOKIE_NAME = 'teams-auth';
export const TEAMS_STORAGE_KEY = 'teams.auth.token';
