// Supabase Edge Function: ai-role-assistant
// Provides optional live Gemini AI responses scoped to either Student or Instructor roles.
// When GEMINI_API_KEY is not configured in Supabase Edge Function secrets, returns 501 so
// clients cleanly fall back to the built-in context-aware institutional assistant engine.

import { serve } from 'https://deno.land/std@0.177.0/http/server.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const geminiKey = Deno.env.get('GEMINI_API_KEY');
    if (!geminiKey) {
      return new Response(
        JSON.stringify({ error: 'GEMINI_API_KEY not configured; use client assistant fallback.' }),
        { status: 501, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const { role, message, context, history } = await req.json();
    const isInstructor = role === 'instructor';

    const systemInstruction = isInstructor
      ? `You are the IIECM Faculty AI Assistant helping an Instructor. Answer concisely based only on their assigned categories, courses, curriculum rules (recorded videos are append-only/immutable), live class scheduling (class link is mandatory), and enrolled student roster. Context JSON: ${JSON.stringify(context ?? {})}`
      : `You are the IIECM Student AI Assistant helping an enrolled Student. Answer concisely based on their enrolled courses, upcoming live classes, assignments, MCQ assessments, results, notifications, and fee payments. Context JSON: ${JSON.stringify(context ?? {})}`;

    const contents = [
      ...(Array.isArray(history) ? history : []).map((h: { role: string; content: string }) => ({
        role: h.role === 'assistant' ? 'model' : 'user',
        parts: [{ text: h.content }],
      })),
      { role: 'user', parts: [{ text: String(message ?? '') }] },
    ];

    const resp = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=${geminiKey}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: systemInstruction }] },
          contents,
        }),
      }
    );

    if (!resp.ok) {
      return new Response(
        JSON.stringify({ error: 'AI service unavailable' }),
        { status: 502, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const data = await resp.json();
    const reply = data?.candidates?.[0]?.content?.parts?.[0]?.text ?? '';
    return new Response(
      JSON.stringify({ reply }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: err instanceof Error ? err.message : 'Unexpected error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
