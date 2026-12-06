-- =====================================================================
-- windsurf.pe · Cuentas del Circuito Peruano de Windsurf (Supabase)
-- Tipos de cuenta: rider, familia (papá/mamá/tutor), aficionado.
-- Solo los perfiles de rider aprobados se ven en público.
-- Toda foto queda pendiente hasta que un admin la aprueba.
-- =====================================================================

-- ---------- cuentas: una por persona que inicia sesión ----------
create table public.cuentas (
  id uuid primary key references auth.users on delete cascade,
  tipo text not null check (tipo in ('rider','familia','aficionado')),
  nombre text not null check (char_length(nombre) between 1 and 40),
  apellido text not null check (char_length(apellido) between 1 and 40),
  es_admin boolean not null default false,
  bloqueada boolean not null default false,
  motivo_bloqueo text,
  acepto_terminos timestamptz not null,
  creada timestamptz not null default now()
);
alter table public.cuentas enable row level security;

create or replace function public.es_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select es_admin and not bloqueada from public.cuentas where id = auth.uid()), false)
$$;
create or replace function public.cuenta_activa() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select not bloqueada from public.cuentas where id = auth.uid()), false)
$$;
create or replace function public.tipo_cuenta() returns text
language sql stable security definer set search_path = public as $$
  select tipo from public.cuentas where id = auth.uid()
$$;
-- para que los visitantes puedan comprobar si un perfil es visible sin leer la tabla de cuentas
create or replace function public.cuenta_ok(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select not bloqueada from public.cuentas where id = c), false)
$$;

create policy "ver mi cuenta" on public.cuentas for select to authenticated
  using (id = auth.uid() or public.es_admin());
create policy "crear mi cuenta" on public.cuentas for insert to authenticated
  with check (id = auth.uid() and es_admin = false and bloqueada = false);
create policy "editar mi cuenta" on public.cuentas for update to authenticated
  using (id = auth.uid() and not bloqueada) with check (id = auth.uid());

grant select on public.cuentas to authenticated;
grant insert (id, tipo, nombre, apellido, acepto_terminos) on public.cuentas to authenticated;
grant update (tipo, nombre, apellido) on public.cuentas to authenticated;

-- ---------- riders: perfiles públicos (solo cuando están aprobados) ----------
create table public.riders (
  id uuid primary key default gen_random_uuid(),
  cuenta_id uuid not null references public.cuentas on delete cascade,
  nombre text not null check (char_length(nombre) between 1 and 40),
  apellido text not null check (char_length(apellido) between 1 and 40),
  nombre_resultados text check (char_length(nombre_resultados) <= 80),
  rama text check (rama in ('M','F')),
  modalidades text[] not null default '{}',
  categoria text check (char_length(categoria) <= 30),
  nivel text check (nivel in ('amateur','pro')),
  club text check (char_length(club) <= 80),
  ciudad text check (char_length(ciudad) <= 60),
  bio text check (char_length(bio) <= 600),
  sponsors text check (char_length(sponsors) <= 200),
  instagram text check (char_length(instagram) <= 60),
  tiktok text check (char_length(tiktok) <= 60),
  youtube text check (char_length(youtube) <= 120),
  web text check (char_length(web) <= 120),
  foto text,                          -- ruta de la foto de perfil ya aprobada
  estado text not null default 'pendiente' check (estado in ('pendiente','aprobado','rechazado')),
  motivo text,                        -- por qué se rechazó (lo ve el dueño)
  menor_14 boolean not null default false,
  consentimiento_tutor timestamptz,   -- cuándo el papá/mamá dio su consentimiento
  creado timestamptz not null default now(),
  actualizado timestamptz not null default now(),
  check (not menor_14 or consentimiento_tutor is not null)
);
alter table public.riders enable row level security;
-- una cuenta de rider tiene un solo perfil propio; una cuenta de familia puede tener varios hijos menores de 14
create unique index riders_uno_propio on public.riders (cuenta_id) where not menor_14;

create or replace function public.soy_dueno_rider(r uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.riders where id = r and cuenta_id = auth.uid())
$$;

create policy "riders aprobados visibles" on public.riders for select to anon, authenticated
  using (
    (estado = 'aprobado' and public.cuenta_ok(cuenta_id))
    or cuenta_id = auth.uid() or public.es_admin()
  );
create policy "crear perfil de rider" on public.riders for insert to authenticated
  with check (
    cuenta_id = auth.uid() and public.cuenta_activa()
    and ( (not menor_14 and public.tipo_cuenta() = 'rider')
       or (menor_14 and public.tipo_cuenta() = 'familia' and consentimiento_tutor is not null) )
  );
create policy "editar mi perfil de rider" on public.riders for update to authenticated
  using (cuenta_id = auth.uid() and public.cuenta_activa()) with check (cuenta_id = auth.uid());
create policy "borrar mi perfil de rider" on public.riders for delete to authenticated
  using (cuenta_id = auth.uid() or public.es_admin());

grant select on public.riders to anon, authenticated;
grant insert (cuenta_id, nombre, apellido, nombre_resultados, rama, modalidades, categoria, nivel, club, ciudad, bio,
              sponsors, instagram, tiktok, youtube, web, menor_14, consentimiento_tutor) on public.riders to authenticated;
grant update (nombre, apellido, nombre_resultados, rama, modalidades, categoria, nivel, club, ciudad, bio,
              sponsors, instagram, tiktok, youtube, web) on public.riders to authenticated;
grant delete on public.riders to authenticated;

create or replace function public.tocar_actualizado() returns trigger language plpgsql as $$
begin new.actualizado := now(); return new; end $$;
create trigger riders_actualizado before update on public.riders
  for each row execute function public.tocar_actualizado();

-- ---------- datos privados del rider (no se publican) ----------
create table public.riders_privado (
  rider_id uuid primary key references public.riders on delete cascade,
  nacimiento date not null check (nacimiento > date '1930-01-01' and nacimiento < current_date)
);
alter table public.riders_privado enable row level security;
create policy "ver mis datos privados" on public.riders_privado for select to authenticated
  using (public.soy_dueno_rider(rider_id) or public.es_admin());
create policy "guardar mis datos privados" on public.riders_privado for insert to authenticated
  with check (public.soy_dueno_rider(rider_id));
create policy "editar mis datos privados" on public.riders_privado for update to authenticated
  using (public.soy_dueno_rider(rider_id)) with check (public.soy_dueno_rider(rider_id));
grant select, insert, update on public.riders_privado to authenticated;

-- los menores de 14 solo pueden tener perfil creado por su papá/mamá
create or replace function public.revisar_edad() returns trigger
language plpgsql security definer set search_path = public as $$
declare es_menor boolean;
begin
  select menor_14 into es_menor from public.riders where id = new.rider_id;
  if not es_menor and new.nacimiento > (current_date - interval '14 years') then
    raise exception 'menor_de_14' using hint = 'Los menores de 14 años necesitan que su papá o mamá cree el perfil desde una cuenta de familia.';
  end if;
  return new;
end $$;
create trigger riders_privado_edad before insert or update on public.riders_privado
  for each row execute function public.revisar_edad();

-- ---------- fotos: todas pasan por aprobación ----------
create table public.fotos (
  id uuid primary key default gen_random_uuid(),
  rider_id uuid not null references public.riders on delete cascade,
  cuenta_id uuid not null default auth.uid() references public.cuentas on delete cascade,
  ruta text not null unique,
  tipo text not null check (tipo in ('perfil','album')),
  estado text not null default 'pendiente' check (estado in ('pendiente','aprobada','rechazada')),
  motivo text,
  creada timestamptz not null default now(),
  revisada timestamptz
);
alter table public.fotos enable row level security;
create index fotos_rider on public.fotos (rider_id);

create or replace function public.foto_publica(ruta_foto text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.fotos f join public.riders r on r.id = f.rider_id
                 where f.ruta = ruta_foto and f.estado = 'aprobada' and r.estado = 'aprobado' and public.cuenta_ok(r.cuenta_id))
$$;

create policy "fotos aprobadas visibles" on public.fotos for select to anon, authenticated
  using (
    public.foto_publica(ruta)
    or cuenta_id = auth.uid() or public.es_admin()
  );
create policy "subir foto" on public.fotos for insert to authenticated
  with check (cuenta_id = auth.uid() and public.cuenta_activa() and public.soy_dueno_rider(rider_id)
              and ruta like auth.uid()::text || '/%');
create policy "borrar mi foto" on public.fotos for delete to authenticated
  using (cuenta_id = auth.uid() or public.es_admin());
grant select on public.fotos to anon, authenticated;
grant insert (rider_id, ruta, tipo) on public.fotos to authenticated;
grant delete on public.fotos to authenticated;

-- límites: 40 fotos por rider y 10 pendientes por cuenta
create or replace function public.limite_fotos() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.fotos where rider_id = new.rider_id and estado <> 'rechazada') >= 40 then
    raise exception 'limite_fotos' using hint = 'Cada rider puede tener hasta 40 fotos.';
  end if;
  if (select count(*) from public.fotos where cuenta_id = new.cuenta_id and estado = 'pendiente') >= 10 then
    raise exception 'limite_pendientes' using hint = 'Tienes 10 fotos esperando aprobación. Espera a que se revisen para subir más.';
  end if;
  return new;
end $$;
create trigger fotos_limite before insert on public.fotos
  for each row execute function public.limite_fotos();

-- ---------- seguir riders (cuentas de familia, aficionados y riders) ----------
create table public.seguidos (
  cuenta_id uuid not null default auth.uid() references public.cuentas on delete cascade,
  rider_id uuid not null references public.riders on delete cascade,
  creado timestamptz not null default now(),
  primary key (cuenta_id, rider_id)
);
alter table public.seguidos enable row level security;
create policy "mis seguidos" on public.seguidos for select to authenticated using (cuenta_id = auth.uid());
create policy "seguir" on public.seguidos for insert to authenticated
  with check (cuenta_id = auth.uid() and public.cuenta_activa());
create policy "dejar de seguir" on public.seguidos for delete to authenticated using (cuenta_id = auth.uid());
grant select, delete on public.seguidos to authenticated;
grant insert (rider_id) on public.seguidos to authenticated;

-- ---------- reportes de contenido ----------
create table public.reportes (
  id uuid primary key default gen_random_uuid(),
  cuenta_id uuid not null default auth.uid() references public.cuentas on delete cascade,
  rider_id uuid references public.riders on delete cascade,
  foto_id uuid references public.fotos on delete cascade,
  motivo text not null check (char_length(motivo) between 3 and 500),
  creado timestamptz not null default now()
);
alter table public.reportes enable row level security;
create policy "reportar" on public.reportes for insert to authenticated
  with check (cuenta_id = auth.uid() and public.cuenta_activa());
create policy "admin ve reportes" on public.reportes for select to authenticated using (public.es_admin());
create policy "admin cierra reportes" on public.reportes for delete to authenticated using (public.es_admin());
grant insert (rider_id, foto_id, motivo) on public.reportes to authenticated;
grant select, delete on public.reportes to authenticated;

-- ---------- acciones de administración ----------
create or replace function public.admin_rider(p_rider uuid, p_estado text, p_motivo text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'solo_admin'; end if;
  if p_estado not in ('pendiente','aprobado','rechazado') then raise exception 'estado_invalido'; end if;
  update public.riders set estado = p_estado, motivo = case when p_estado = 'rechazado' then p_motivo end
   where id = p_rider;
end $$;

create or replace function public.admin_foto(p_foto uuid, p_estado text, p_motivo text default null)
returns void language plpgsql security definer set search_path = public as $$
declare f public.fotos;
begin
  if not public.es_admin() then raise exception 'solo_admin'; end if;
  if p_estado not in ('aprobada','rechazada') then raise exception 'estado_invalido'; end if;
  update public.fotos set estado = p_estado, motivo = case when p_estado = 'rechazada' then p_motivo end, revisada = now()
   where id = p_foto returning * into f;
  if p_estado = 'aprobada' and f.tipo = 'perfil' then
    update public.riders set foto = f.ruta where id = f.rider_id;
  end if;
end $$;

create or replace function public.admin_bloquear(p_cuenta uuid, p_motivo text, p_bloquear boolean default true)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'solo_admin'; end if;
  if p_cuenta = auth.uid() then raise exception 'no_puedes_bloquearte'; end if;
  update public.cuentas set bloqueada = p_bloquear, motivo_bloqueo = case when p_bloquear then p_motivo end
   where id = p_cuenta;
  if p_bloquear then
    update public.riders set estado = 'rechazado', motivo = 'Cuenta bloqueada: ' || coalesce(p_motivo, '')
     where cuenta_id = p_cuenta;
  end if;
end $$;

-- derecho de cancelación: cualquiera puede borrar su cuenta y todos sus datos
create or replace function public.borrar_mi_cuenta() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'sin_sesion'; end if;
  delete from auth.users where id = auth.uid();
end $$;

revoke all on function public.admin_rider(uuid, text, text) from public, anon;
revoke all on function public.admin_foto(uuid, text, text) from public, anon;
revoke all on function public.admin_bloquear(uuid, text, boolean) from public, anon;
revoke all on function public.borrar_mi_cuenta() from public, anon;
grant execute on function public.admin_rider(uuid, text, text) to authenticated;
grant execute on function public.admin_foto(uuid, text, text) to authenticated;
grant execute on function public.admin_bloquear(uuid, text, boolean) to authenticated;
grant execute on function public.borrar_mi_cuenta() to authenticated;
grant execute on function public.es_admin(), public.cuenta_ok(uuid), public.foto_publica(text), public.cuenta_activa(), public.tipo_cuenta(), public.soy_dueno_rider(uuid) to anon, authenticated;

-- ---------- almacenamiento de fotos (privado; se sirve con enlaces firmados) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', false, 8388608, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy "subir a mi carpeta" on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and (storage.foldername(name))[1] = auth.uid()::text and public.cuenta_activa());
create policy "ver fotos permitidas" on storage.objects for select to anon, authenticated
  using (bucket_id = 'fotos' and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.es_admin()
    or public.foto_publica(name)));
create policy "borrar mis fotos o admin" on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and ((storage.foldername(name))[1] = auth.uid()::text or public.es_admin()));
