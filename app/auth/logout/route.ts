// c:/Users/HP/Desktop/konneqta-teams/app/auth/logout/route.ts

import { NextResponse } from 'next/server';
import { TEAMS_AUTH_COOKIE_NAME } from '@/lib/supabase/config';
import { createClient } from '@/lib/supabase/server';

export async function POST(request: Request) {
  const supabase = await createClient();
  await supabase.auth.signOut();

  const response = NextResponse.redirect(new URL('/', request.url));
  
  // Explicitly clear only teams' auth cookies
  response.cookies.delete(TEAMS_AUTH_COOKIE_NAME);
  response.cookies.delete(`${TEAMS_AUTH_COOKIE_NAME}-code-verifier`);
  
  return response;
}
