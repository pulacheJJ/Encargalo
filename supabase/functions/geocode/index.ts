import { createClient } from '@supabase/supabase-js';
import { resolveDistrict } from './resolve.ts';
import { parsePlaceRequest, photonPlaces, photonUrl, type PlaceRequest } from './places.ts';

// Authenticated, explicit delivery-place lookups. No autocomplete, arbitrary
// provider URLs, background tracking or paid key. Photon permits moderate use
// of its public demo; the shared cloud gate/cache limits every app instance.
Deno.serve(async (req) => {
 if(req.method!=='GET')return new Response('Método no permitido',{status:405});
 const base=Deno.env.get('SUPABASE_URL')!;
 const client=createClient(base,Deno.env.get('SUPABASE_ANON_KEY')!,{
  global:{headers:{Authorization:req.headers.get('Authorization')??''}},
 });
 const {data:user,error:authError}=await client.auth.getUser();
 if(authError||!user.user)return Response.json({error:'Sesión requerida'},{status:401});
 const params=new URL(req.url).searchParams;
 const mode=params.get('mode');
 const direct=mode==='place_access';
 if(mode==='map_config'){
  const tileUrl=Deno.env.get('MAP_TILE_URL')??'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  const parsed=new URL(tileUrl);
  if(parsed.protocol!=='https:'||parsed.username||!['{z}','{x}','{y}'].every(p=>tileUrl.includes(p))){
   return Response.json({error:'Configuración del mapa no válida.'},{status:503});
  }
  return Response.json({tile_url:tileUrl,attribution:Deno.env.get('MAP_ATTRIBUTION')??'© OpenStreetMap contributors',
   places_provider:'Photon · OpenStreetMap',places_policy:'https://github.com/komoot/photon#demo-server'});
 }
 let input:PlaceRequest;
 const legacy=!mode;
 try{
  if(legacy){
   const {data:catalog,error}=await client.from('locations').select('code,province,district').eq('region','Piura');
   if(error||!catalog?.length)return Response.json({error:'Buscador no disponible'},{status:503});
   const district=resolveDistrict(catalog,{code:params.get('code'),q:params.get('q')});
   if(!district.ok)return Response.json({error:district.error},{status:district.status});
   input={mode:'place_search',query:district.query};
  }else{
   const placeParams=new URLSearchParams(params);
   if(direct)placeParams.set('mode',params.get('action')??'');
   input=parsePlaceRequest(placeParams);
  }
 }catch(e){return Response.json({error:e instanceof Error?e.message:'Consulta no válida.'},{status:400});}
 // Hash cache keys, not raw typed references or the user's GPS coordinates.
 const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify({legacy,...input})));
 const key=(direct?'place-access-v1:':'places-v1:')+Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('');
 const db=createClient(base,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
 const {data:reservation,error}=await db.rpc('geocode_reserve',{p_query:key});
 if(error||!reservation)return Response.json({error:'El buscador no está disponible. Conserva tu referencia manual.'},{status:503});
 if(reservation.cached)return Response.json(reservation.cached);
 if(reservation.busy)return Response.json({error:'Espera unos segundos antes de buscar o identificar otro punto.'},{status:429});
 if(direct){
  // Public Photon rejects this datacenter's outbound IP (HTTP 403). The app
  // consults it directly after consent, retaining this global admission gate.
  // Never forward a JWT/service key to Photon, or cache user-supplied results.
  await db.rpc('geocode_finish',{p_query:key,p_result:null});
  return Response.json({provider_url:photonUrl(input,Deno.env.get('PLACE_GEOCODER_URL')??'https://photon.komoot.io').toString()});
 }
 let failureCode='places_network';
 try{
  const url=photonUrl(input,Deno.env.get('PLACE_GEOCODER_URL')??'https://photon.komoot.io');
  const response=await fetch(url,{headers:{'User-Agent':'Encargalo-UNP/1.2 (+https://github.com/pulacheJJ/Encargalo)',
   'Accept':'application/json','Accept-Language':'es'},signal:AbortSignal.timeout(12000)});
  if(!response.ok){failureCode=`places_http_${response.status}`;throw new Error('Proveedor no disponible');}
  failureCode='places_response';
  const places=photonPlaces(await response.json());
  const result=legacy?places.map(p=>({display_name:[p.name,p.address].filter(Boolean).join(', '),lat:String(p.latitude),lon:String(p.longitude)})):
   {places,attribution:'© OpenStreetMap contributors · Photon',approximate:input.mode==='reverse'};
  const {error:cacheError}=await db.rpc('geocode_finish',{p_query:key,p_result:result});
  if(cacheError){failureCode='places_cache';throw new Error('Cache no disponible');}
  return Response.json(result);
 }catch{
  await db.rpc('geocode_finish',{p_query:key,p_result:null});
  return Response.json({error:'No se pudo consultar el lugar. El punto y la referencia manual se conservan.',code:failureCode},{status:503});
 }
});
