import { createClient } from '@supabase/supabase-js';
import { resolveDistrict } from './resolve.ts';
// No es un geocodificador genérico: solo consultas manuales de distritos de Piura.
Deno.serve(async (req) => {
 if (req.method !== 'GET') return new Response('Método no permitido', { status: 405 });
 const auth = req.headers.get('Authorization') ?? '';
 const base = Deno.env.get('SUPABASE_URL')!;
 const client = createClient(base, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: auth } } });
 const { data: user, error: authError } = await client.auth.getUser();
 if (authError || !user.user) return Response.json({ error: 'Sesión requerida' }, { status: 401 });
 const params = new URL(req.url).searchParams;
 const { data: catalog, error: catalogError } = await client.from('locations').select('code,province,district').eq('region', 'Piura');
 if (catalogError || !catalog?.length) return Response.json({ error: 'Buscador no disponible' }, { status: 503 });
 const resolved = resolveDistrict(catalog, { code: params.get('code'), q: params.get('q') });
 if (!resolved.ok) return Response.json({ error: resolved.error }, { status: resolved.status });
 const query = resolved.query;
 const db = createClient(base, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
 const { data: reservation, error } = await db.rpc('geocode_reserve', { p_query: query });
 if (error) return Response.json({ error: 'Buscador no disponible' }, { status: 503 });
 if (reservation.cached) return Response.json(reservation.cached);
 if (reservation.busy) return Response.json({ error: 'Espere unos segundos antes de volver a buscar.' }, { status: 429 });
 try {
  const endpoint = Deno.env.get('GEOCODER_URL') ?? 'https://nominatim.openstreetmap.org/search';
  const contact = Deno.env.get('GEOCODER_CONTACT');
  if (!contact) throw new Error('Falta contacto identificable del responsable');
  const url = new URL(endpoint);
  url.search = new URLSearchParams({ q: query, format: 'jsonv2', countrycodes: 'pe', limit: '3' }).toString();
  const response = await fetch(url, { headers: { 'User-Agent': `Encargalo-UNP/1.0 (${contact})`, 'Accept-Language': 'es' }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error('Proveedor no disponible');
  const results = await response.json();
  if (!Array.isArray(results)) throw new Error('Respuesta inválida');
  const safe = results.map(p => ({ display_name: p.display_name, lat: p.lat, lon: p.lon }));
  const { error: cacheError } = await db.rpc('geocode_finish', { p_query: query, p_result: safe });
  if (cacheError) throw cacheError;
  return Response.json(safe);
 } catch {
  await db.rpc('geocode_finish', { p_query: query, p_result: null });
  return Response.json({ error: 'No se obtuvo una referencia. Se puede escribir manualmente.' }, { status: 503 });
 }
});
