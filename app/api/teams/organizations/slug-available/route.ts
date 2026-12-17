import Joi from 'joi';
import { NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';

const slugSchema = Joi.string()
  .lowercase()
  .pattern(/^[a-z0-9]+(?:-[a-z0-9]+)*$/)
  .min(3)
  .max(50)
  .required();

export async function GET(request: Request) {
  const supabase = await createClient();
  const {
    data: { user },
    error: userError,
  } = await supabase.auth.getUser();

  if (userError || !user) {
    return NextResponse.json(
      { error: 'Sign in to check workspace URLs.' },
      { status: 401 },
    );
  }

  const slug = new URL(request.url).searchParams.get('slug') ?? '';
  const { error: validationError, value } = slugSchema.validate(slug);
  if (validationError) {
    return NextResponse.json(
      { error: 'Check the workspace URL and try again.', available: false },
      { status: 400 },
    );
  }

  const { data, error } = await supabase.rpc('organization_slug_available', {
    p_slug: value,
  });

  if (error || typeof data !== 'boolean') {
    console.error(
      '[teams/organizations/slug-available] check failed:',
      error?.message,
    );
    return NextResponse.json(
      { error: 'We could not check that URL right now. Please try again.' },
      { status: 500 },
    );
  }

  return NextResponse.json({ available: data });
}