-- Same-name districts (for example Salitral in Morropón and Sullana) cannot be
-- resolved by name. publish_request_v2 already knows the chosen ubigeo code, so
-- it hands that code to the validation trigger for the current transaction only.
-- The trigger still verifies the code against the catalog (Piura, same district
-- name), so the hint cannot bypass the territorial catalog.
create or replace function private.validate_request_location() returns trigger language plpgsql set search_path='' as $$
declare location public.locations;matches integer;matched text;hinted text:=nullif(current_setting('encargalo.location_code',true),'');
begin
 if tg_op='UPDATE' then
  if new.location_code is not distinct from old.location_code and lower(new.district)<>lower(old.district) then new.location_code:=null; end if;
 end if;
 if new.location_code is null then
  if hinted is not null and exists(select 1 from public.locations where code=hinted and region='Piura' and lower(district)=lower(trim(new.district))) then
   new.location_code:=hinted;
  else
   select count(*),min(code) into matches,matched from public.locations where region='Piura' and lower(district)=lower(trim(new.district));
   if matches<>1 then raise exception 'Selecciona el distrito desde el catalogo territorial'; end if;
   new.location_code:=matched;
  end if;
 end if;
 select * into location from public.locations where code=new.location_code;
 if not found or location.region<>'Piura' then raise exception 'El punto de servicio debe pertenecer a Piura'; end if;
 new.district:=location.district;
 return new;
end $$;

create or replace function public.publish_request_v2(p_data jsonb,p_operation uuid,p_expected_version integer)
returns public.requests language plpgsql security definer set search_path='' as $$
declare r public.requests; location public.locations; spec jsonb:=coalesce(p_data->'specifications','{}'::jsonb); item record;
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and role='cliente') then raise exception 'Solo cliente' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_data->>'id',0));
 select * into r from public.requests where id=(p_data->>'id')::uuid for update;
 if found then
  if r.owner_id is distinct from auth.uid() then raise exception 'Sin autorizacion' using errcode='42501'; end if;
  if r.last_operation=p_operation then return r; end if;
 end if;
 select * into location from public.locations where code=p_data->>'location_code';
 if not found or location.region<>'Piura' then raise exception 'El punto de servicio debe pertenecer a Piura'; end if;
 if jsonb_typeof(spec)<>'object' then raise exception 'Especificaciones invalidas'; end if;
 for item in select * from jsonb_each(spec) loop
  if item.key not in('material','color','dimensions','design','finish','delivery_mode') or jsonb_typeof(item.value)<>'string' or length(item.value::text)>1000 then raise exception 'Campo de especificacion invalido'; end if;
 end loop;
 perform set_config('encargalo.location_code',location.code,true);
 r:=public.publish_request(p_data||jsonb_build_object('district',location.district),p_operation,p_expected_version);
 perform set_config('encargalo.location_code','',true);
 update public.requests set location_code=location.code,specifications=spec where id=r.id returning * into r;
 return r;
end $$;
