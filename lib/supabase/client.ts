// c:/Users/HP/Desktop/konneqta-teams/lib/supabase/client.ts
'use client';

import { TEAMS_AUTH_COOKIE_NAME, TEAMS_STORAGE_KEY, getSupabaseConfig } from './config';

import { createBrowserClient } from '@supabase/ssr';

export function createClient() {
  const { url, key } = getSupabaseConfig();
  
  return createBrowserClient(url, key, {
    auth: {
      storageKey: TEAMS_STORAGE_KEY,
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
