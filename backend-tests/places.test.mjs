import {test} from 'node:test';
import assert from 'node:assert/strict';
import {parsePlaceRequest,photonPlaces,photonUrl} from '../supabase/functions/geocode/places.ts';

const feature=(properties={},coordinates=[-80.6266,-5.1971])=>({type:'Feature',geometry:{type:'Point',coordinates},
 properties:{osm_type:'W',osm_id:123,name:'Plaza Mayor de Piura',city:'Piura',country:'Perú',countrycode:'PE',...properties}});
test('Lugares: búsqueda explícita, texto acotado y modos desconocidos rechazados',()=>{
 assert.deepEqual(parsePlaceRequest(new URLSearchParams({mode:'place_search',q:'  Plaza   Mayor Piura  '})),{mode:'place_search',query:'Plaza Mayor Piura'});
 for(const query of ['', 'ab', 'x'.repeat(181)])assert.throws(()=>parsePlaceRequest(new URLSearchParams({mode:'place_search',q:query})));
 assert.throws(()=>parsePlaceRequest(new URLSearchParams({mode:'anything'})));
});
test('Lugares: validación del punto inverso rechaza vacíos, no finitos y fuera de Perú',()=>{
 assert.deepEqual(parsePlaceRequest(new URLSearchParams({mode:'reverse',lat:'-5.19',lon:'-80.63'})),{mode:'reverse',latitude:-5.19,longitude:-80.63});
 for(const [lat,lon] of [['',''],['NaN','-80'],['-5','Infinity'],['40','-80'],['-5','-120']]){
  assert.throws(()=>parsePlaceRequest(new URLSearchParams({mode:'reverse',lat,lon})));
 }
});
test('Lugares: consulta HTTPS acotada a Piura, sin URL controlada por el usuario',()=>{
 const url=photonUrl({mode:'place_search',query:'Hospital Santa Rosa'});
 assert.equal(url.origin,'https://photon.komoot.io');assert.equal(url.pathname,'/api/');
 assert.equal(url.searchParams.get('bbox'),'-81.5,-6.7,-79.0,-3.2');assert.equal(url.searchParams.get('limit'),'6');
 assert.equal(url.searchParams.get('q'),'Hospital Santa Rosa');
 assert.throws(()=>photonUrl({mode:'reverse',latitude:-5,longitude:-80},'http://provider.invalid'));
});
test('Lugares: respuesta con nombre y dirección, sin trasladar campos extra privados',()=>{
 const rows=photonPlaces({features:[feature({street:'Calle Lima',housenumber:'120',ignored:'no compartir'})]});
 assert.equal(rows[0].name,'Plaza Mayor de Piura');assert.equal(rows[0].latitude,-5.1971);
 assert.match(rows[0].address,/Calle Lima 120/);
 assert.deepEqual(Object.keys(rows[0]).sort(),['address','id','latitude','longitude','name']);
});
test('Lugares: filtra puntos inválidos, otros países y respuestas duplicadas',()=>{
 const rows=photonPlaces({features:[feature(),feature(),feature({osm_id:2,countrycode:'EC'}),feature({osm_id:3},[-80,Infinity]),feature({osm_id:4},[-80,40])]});
 assert.equal(rows.length,1);
});
test('Lugares: sin nombre usa la calle; respuesta vacía no inventa una dirección',()=>{
 assert.equal(photonPlaces({features:[feature({name:'',street:'Av. Grau',housenumber:'10'})]})[0].name,'Av. Grau 10');
 assert.deepEqual(photonPlaces({features:[]}),[]);
 assert.throws(()=>photonPlaces({wrong:[]}));
});
