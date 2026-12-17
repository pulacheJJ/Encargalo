// Real authenticated provider/RPC acceptance. Never prints credentials or uses
// an admin token for business operations. Only existing dedicated test users.
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { photonPlaces } from '../supabase/functions/geocode/places.ts';
const root=fileURLToPath(new URL('../',import.meta.url));
const config=JSON.parse(await Deno.readTextFile(join(root,'config/public.json')));
if(config.SUPABASE_URL!=='https://thptipcvzevxuysjqvyq.supabase.co')throw new Error('Proyecto no autorizado');
const report:Record<string,unknown>={date:new Date().toISOString(),version:'1.2.0+6',physical_device_verified:false,provider_transport:'Direct HTTPS after authenticated cloud admission; provider fetch executed on this computer, not an Android phone',checks:[]};
const checks=report.checks as {name:string;passed:boolean}[];
function check(value:unknown,name:string):asserts value {checks.push({name,passed:!!value});if(!value)throw new Error(name);}
const clients:SupabaseClient[]=[];
async function rpc(c:SupabaseClient,name:string,args:Record<string,unknown>){const r=await c.rpc(name,args);if(r.error)throw new Error(`${name}: ${r.error.code}`);return Array.isArray(r.data)?r.data[0]:r.data;}
const pause=()=>new Promise(resolve=>setTimeout(resolve,2200)); // Respect the global provider gate, not autocomplete.
try{
 const accounts=JSON.parse(await Deno.readTextFile(join(root,'.secrets/cloud-test-accounts.json')));
 for(const account of [accounts[0],accounts[1],accounts[3]]){
  const c=createClient(config.SUPABASE_URL,config.SUPABASE_ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false}});clients.push(c);
  const login=await c.auth.signInWithPassword({email:account.email,password:account.password});check(!login.error,'Auth de cuenta dedicada de prueba');
 }
 const [owner,business,outsider]=clients;
 const session=(await owner.auth.getSession()).data.session!;
 async function geocode(params:Record<string,string>,authenticated=true){
  const url=new URL('/functions/v1/geocode',config.SUPABASE_URL);url.search=new URLSearchParams(params).toString();
  const direct=['place_search','reverse'].includes(params.mode);
  if(direct)url.search=new URLSearchParams({...params,mode:'place_access',action:params.mode}).toString();
  const r=await fetch(url,{headers:{apikey:config.SUPABASE_ANON_KEY,...(authenticated?{Authorization:`Bearer ${session.access_token}`}:{})}});
  const data=await r.json();
  if(direct&&r.status===200){
   const provider=await fetch(data.provider_url,{headers:{Accept:'application/json','User-Agent':'Encargalo-UNP/1.2 (+https://github.com/pulacheJJ/Encargalo)'}});
   return {status:provider.status,data:provider.ok?{places:photonPlaces(await provider.json())}:{code:`provider_http_${provider.status}`}};
  }
  return {status:r.status,data};
 }
 check((await geocode({mode:'map_config'},false)).status===401,'Sin sesión no accede al proxy');
 const settings=await geocode({mode:'map_config'});check(settings.status===200&&settings.data.tile_url==='https://tile.openstreetmap.org/{z}/{x}/{y}.png','Configuración OSM real desde cloud');
 const invalid:Record<string,string>[]=[{mode:'place_search',q:'a'},{mode:'reverse',lat:'40',lon:'-80'},{mode:'unknown'}];
 for(const params of invalid){
  check((await geocode(params)).status===400,'Entrada inválida rechazada antes del proveedor');
 }
 const search=await geocode({mode:'place_search',q:'Plaza Mayor de Piura'});
 report.search_status=search.status;
 if(search.status!==200)report.provider_failure=search.data;
 check(search.status===200&&search.data.places.length>0,'Photon devuelve lugares reales por el transporte directo autorizado por Supabase');
 const place=search.data.places.find((p:{name:string})=>/Plaza.*Piura/i.test(p.name))??search.data.places[0];report.public_place=place;
 check(typeof place.name==='string'&&place.name.length>2&&place.latitude<0&&place.longitude<0,'Lugar con nombre legible y coordenadas válidas');
 await pause();
 const admissions=await Promise.all(['Plaza de Piura','Hospital de Piura'].map(q=>geocode({mode:'place_access',action:'place_search',q})));
 check(admissions.filter(r=>r.status===200).length===1&&admissions.filter(r=>r.status===429).length===1,'Compuerta global admite una consulta concurrente y limita la otra con HTTP 429');
 await pause();
 const reverse=await geocode({mode:'reverse',lat:String(place.latitude),lon:String(place.longitude)});
 report.reverse_status=reverse.status;check(reverse.status===200&&reverse.data.places.length>0,'Identificación inversa real por el transporte directo autorizado');
 await pause();
 const legacy=await geocode({code:'200101'});report.legacy_status=legacy.status;
 report.legacy_proxy_available=legacy.status===200;
 if(legacy.status===200)check(Array.isArray(legacy.data)&&typeof legacy.data[0]?.display_name==='string','Contrato legado conserva su formato');
 else report.legacy_limitation='Provider rejects datacenter proxy; current app uses direct transport. Not counted as a passing geocoder check.';
 const reference=`${place.name} · ${place.address}`.slice(0,1000);
 const requestId=crypto.randomUUID();report.fixture_request=requestId;
 const data={id:requestId,title:'[PRUEBA MAPA] Punto nombrado de entrega',detail:'Prueba autorizada del selector de lugares; no representa un encargo comercial.',quantity:10,category_id:'estampado',location_code:'200101',district:'Piura',desired_date:new Date(Date.now()+7*86400000).toISOString().slice(0,10),photos:[],specifications:{},
  delivery:{reference,latitude:place.latitude,longitude:place.longitude,accuracy:null,captured_at:new Date().toISOString(),approximate:false}};
 const request=await rpc(owner,'publish_request_v2',{p_data:data,p_operation:crypto.randomUUID(),p_expected_version:0});
 check(request.location_code==='200101','El lugar no sustituye el distrito canónico');
 const stored=await owner.from('request_delivery').select('*').eq('request_id',requestId).single();
 check(!stored.error&&stored.data.reference===reference&&stored.data.accuracy===null&&stored.data.latitude===place.latitude,'Referencia y punto reales persistidos sin precisión GPS inventada');
 const privateBefore=await business.from('request_delivery').select('*').eq('request_id',requestId);
 check(!privateBefore.error&&privateBefore.data?.length===0,'Negocio no ve punto ni referencia antes del acuerdo');
 const quote=await rpc(business,'submit_quote',{p_data:{id:crypto.randomUUID(),request_id:requestId,total_cents:10000,promised_date:new Date(Date.now()+5*86400000).toISOString().slice(0,10),expires_at:new Date(Date.now()+2*86400000).toISOString(),conditions:'[PRUEBA MAPA] Sin transacción monetaria real.'},p_operation:crypto.randomUUID(),p_expected_version:0});
 const order=await rpc(owner,'accept_quote',{p_quote:quote.id,p_operation:crypto.randomUUID()});report.fixture_order=order.id;
 const authorized=await business.from('request_delivery').select('*').eq('request_id',requestId).single();
 check(!authorized.error&&authorized.data.reference===reference&&authorized.data.accuracy===null,'Negocio adjudicado recibe la referencia legible y el punto confirmado');
 const denied=await outsider.from('request_delivery').select('*').eq('request_id',requestId);
 check(!denied.error&&denied.data?.length===0,'Cuenta ajena no ve la referencia del lugar');
 report.result='PASS';
}catch(e){report.result='FAIL';report.error=e instanceof Error?e.message:'Error';}
finally{
 for(const c of clients)await c.auth.signOut({scope:'local'});
 const stamp=new Date().toISOString().replaceAll(/[^0-9A-Za-z]/g,'-');
 await Deno.writeTextFile(join(root,`../encargalo_documentacion/evidencias/mapa-cloud-${stamp}.json`),JSON.stringify(report,null,2));
 console.log(JSON.stringify(report,null,2));
}
if(report.result!=='PASS')Deno.exit(1);
