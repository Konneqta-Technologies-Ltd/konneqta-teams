// c:/Users/HP/Desktop/konneqta-teams/proxy.ts
import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { getSupabaseConfig, TEAMS_AUTH_COOKIE_NAME } from '@/lib/supabase/config';

export async function proxy(request: NextRequest) {
  const { url, key } = getSupabaseConfig();
  let response = NextResponse.next({ request });

  const supabase = createServerClient(url, key, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet, headers) {
        cookiesToSet.forEach(({ name, value }) => {
          if (name.startsWith(TEAMS_AUTH_COOKIE_NAME)) {
            request.cookies.set(name, value);
          }
        });
        response = NextResponse.next({ request });
        cookiesToSet.forEach(({ name, value, options }) => {
          if (name.startsWith(TEAMS_AUTH_COOKIE_NAME)) {
            response.cookies.set(name, value, {
              ...options,
              domain: process.env.NODE_ENV === 'production' ? 'teams.konneqta.com' : undefined,
            });
          }
        });
        Object.entries(headers).forEach(([name, value]) => {
          response.headers.set(name, value);
        });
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

  await supabase.auth.getClaims();
  return response;
}

export const config = {
  matcher: ['/((?!api|_next/static|_next/image|favicon.ico|.*\\..*).*)'],
};
