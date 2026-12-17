// Pure request validation and Photon normalization. No credentials or I/O.
export type PlaceRequest = { mode: 'place_search'; query: string } |
 { mode: 'reverse'; latitude: number; longitude: number };
export type NamedPlace = {id:string;name:string;address:string;latitude:number;longitude:number};

export function parsePlaceRequest(params: URLSearchParams): PlaceRequest {
 const mode=params.get('mode');
 if(mode==='place_search'){
  const query=(params.get('q')??'').trim().replace(/\s+/g,' ');
  if(query.length<3||query.length>180)throw new Error('Escribe entre 3 y 180 caracteres para buscar un lugar.');
  return {mode,query};
 }
 if(mode==='reverse'){
  const lat=params.get('lat'),lon=params.get('lon');
  const latitude=Number(lat),longitude=Number(lon);
  if(!lat?.trim()||!lon?.trim()||!Number.isFinite(latitude)||!Number.isFinite(longitude)||latitude < -18.5||latitude > 0.1||longitude < -82||longitude > -68){
   throw new Error('La identificación de lugares admite puntos de Perú. Puedes escribir una referencia manual.');
  }
  return {mode,latitude,longitude};
 }
 throw new Error('Modo de búsqueda no permitido.');
}

export function photonUrl(input:PlaceRequest,base='https://photon.komoot.io'):URL{
 const url=new URL(input.mode==='place_search'?'/api/':'/reverse',base);
 if(url.protocol!=='https:')throw new Error('El proveedor requiere HTTPS.');
 url.searchParams.set('limit',input.mode==='place_search'?'6':'1');
 if(input.mode==='place_search'){
  url.searchParams.set('q',input.query);
  // Public searches are focused on the Piura service area, not arbitrary
  // global address enumeration. The selector's canonical ubigeo is unchanged.
  url.searchParams.set('bbox','-81.5,-6.7,-79.0,-3.2');
  url.searchParams.set('lat','-5.1945');url.searchParams.set('lon','-80.6328');
 }else{
  url.searchParams.set('lat',String(input.latitude));url.searchParams.set('lon',String(input.longitude));
 }
 return url;
}

export function photonPlaces(payload:unknown):NamedPlace[]{
 if(!payload||typeof payload!=='object'||!('features' in payload)||!Array.isArray(payload.features))throw new Error('Respuesta de lugares inválida.');
 const seen=new Set<string>();
 const rows:NamedPlace[]=[];
 for(const feature of payload.features.slice(0,12)){
  const p=feature?.properties,c=feature?.geometry?.coordinates;
  if(!p||!Array.isArray(c)||c.length!==2||feature.geometry.type!=='Point')continue;
  const [longitude,latitude]=c;
  if(typeof latitude!=='number'||typeof longitude!=='number'||!Number.isFinite(latitude)||!Number.isFinite(longitude)||latitude < -18.5||latitude > 0.1||longitude < -82||longitude > -68)continue;
  if(p.countrycode&&String(p.countrycode).toUpperCase()!=='PE')continue;
  const text=(v:unknown)=>typeof v==='string'?v.trim().slice(0,200):'';
  const street=[text(p.street),text(p.housenumber)].filter(Boolean).join(' ');
  const name=text(p.name)||street||text(p.district)||text(p.city)||text(p.county);
  if(!name)continue;
  const parts=[street,text(p.district),text(p.city),text(p.county),text(p.state),text(p.country)];
  const address=[...new Set(parts.filter(v=>v&&v!==name))].join(', ').slice(0,750);
  const id=`${p.osm_type??'place'}:${p.osm_id??`${latitude}:${longitude}`}`;
  if(seen.has(id))continue;
  seen.add(id);rows.push({id,name,address,latitude,longitude});
 }
 return rows;
}
