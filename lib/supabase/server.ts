// c:/Users/HP/Desktop/konneqta-teams/lib/supabase/server.ts

import { TEAMS_AUTH_COOKIE_NAME, getSupabaseConfig } from './config';

import { cookies } from 'next/headers';
import { createServerClient } from '@supabase/ssr';

export async function createClient() {
  const cookieStore = await cookies();
  const { url, key } = getSupabaseConfig();

  return createServerClient(url, key, {
    cookies: {
      getAll() {
        return cookieStore.getAll();
      },
      setAll(cookiesToSet) {
        try {
          cookiesToSet.forEach(({ name, value, options }) => {
            if (name.startsWith(TEAMS_AUTH_COOKIE_NAME)) {
              cookieStore.set(name, value, {
                ...options,
                domain: process.env.NODE_ENV === 'production' ? 'teams.konneqta.com' : undefined,
              });
            }
          });
        } catch {
          // Server Components cannot write cookies; proxy.ts persists refreshes.
        }
      },
    },
    cookieOptions: {
      name: TEAMS_AUTH_COOKIE_NAME,
      domain: process.env.NODE_ENV === 'production' ? 'teams.konneqta.com' : undefined,
      path: '/',
      sameSite: 'lax',
      secure: process.env.NODE_ENV === 'production',
    },
  });
}