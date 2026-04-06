-- =============================================
-- MiMascota — Schema completo para Supabase
-- Ejecutar en: Supabase → SQL Editor → Run
-- =============================================

-- Extensión para distancia geográfica
create extension if not exists postgis;

-- =============================================
-- TABLA: usuarios
-- =============================================
create table if not exists usuarios (
  id uuid primary key default gen_random_uuid(),
  email text unique,
  phone text,
  nombre text,
  avatar_url text,
  ciudad text,
  lat double precision,
  lng double precision,
  notif_push boolean default true,
  notif_email boolean default true,
  created_at timestamptz default now()
);

alter table usuarios enable row level security;
create policy "usuarios_self" on usuarios
  for all using (auth.uid() = id);

-- =============================================
-- TABLA: reportes
-- =============================================
create table if not exists reportes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references usuarios(id) on delete cascade,
  tipo text not null check (tipo in ('perdido', 'encontrado')),
  especie text not null check (especie in ('Perro', 'Gato')),
  raza text,
  color text,
  tamanio text check (tamanio in ('Pequeño', 'Mediano', 'Grande')),
  pelaje text,
  edad text,
  collar text,
  caracteristicas text[],
  descripcion text,
  lat double precision not null,
  lng double precision not null,
  ubicacion_texto text,
  radio_km integer default 10,
  activo boolean default true,
  resuelto boolean default false,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

alter table reportes enable row level security;
create policy "reportes_public_read" on reportes
  for select using (true);
create policy "reportes_owner_write" on reportes
  for all using (auth.uid() = user_id);

-- Índice simple para lat/lng
create index if not exists reportes_lat_idx on reportes (lat);
create index if not exists reportes_lng_idx on reportes (lng);

-- =============================================
-- TABLA: fotos
-- =============================================
create table if not exists fotos (
  id uuid primary key default gen_random_uuid(),
  reporte_id uuid references reportes(id) on delete cascade,
  url text not null,
  orden integer default 0,
  created_at timestamptz default now()
);

alter table fotos enable row level security;
create policy "fotos_public_read" on fotos for select using (true);
create policy "fotos_owner_write" on fotos
  for all using (
    auth.uid() = (select user_id from reportes where id = reporte_id)
  );

-- =============================================
-- TABLA: coincidencias (matches)
-- =============================================
create table if not exists coincidencias (
  id uuid primary key default gen_random_uuid(),
  reporte_a uuid references reportes(id) on delete cascade,
  reporte_b uuid references reportes(id) on delete cascade,
  score integer default 0,
  notificado boolean default false,
  resuelto boolean default false,
  created_at timestamptz default now(),
  unique(reporte_a, reporte_b)
);

alter table coincidencias enable row level security;
create policy "coincidencias_involucrados" on coincidencias
  for select using (
    auth.uid() = (select user_id from reportes where id = reporte_a) or
    auth.uid() = (select user_id from reportes where id = reporte_b)
  );

-- =============================================
-- TABLA: mensajes (chat)
-- =============================================
create table if not exists mensajes (
  id uuid primary key default gen_random_uuid(),
  coincidencia_id uuid references coincidencias(id) on delete cascade,
  de_user_id uuid references usuarios(id) on delete cascade,
  para_user_id uuid references usuarios(id) on delete cascade,
  texto text not null,
  leido boolean default false,
  created_at timestamptz default now()
);

alter table mensajes enable row level security;
create policy "mensajes_involucrados" on mensajes
  for all using (
    auth.uid() = de_user_id or auth.uid() = para_user_id
  );

-- =============================================
-- FUNCIÓN: buscar reportes cercanos
-- =============================================
create or replace function buscar_cercanos(
  p_lat double precision,
  p_lng double precision,
  p_radio_km integer,
  p_tipo text,
  p_especie text
)
returns setof reportes
language sql
security definer
as $$
  select r.*
  from reportes r
  where r.activo = true
    and r.resuelto = false
    and r.tipo = p_tipo
    and r.especie = p_especie
    and (
      6371 * acos(
        cos(radians(p_lat)) * cos(radians(r.lat)) *
        cos(radians(r.lng) - radians(p_lng)) +
        sin(radians(p_lat)) * sin(radians(r.lat))
      )
    ) <= p_radio_km
  order by (
    6371 * acos(
      cos(radians(p_lat)) * cos(radians(r.lat)) *
      cos(radians(r.lng) - radians(p_lng)) +
      sin(radians(p_lat)) * sin(radians(r.lat))
    )
  )
  limit 20;
$$;

-- =============================================
-- STORAGE: bucket para fotos
-- =============================================
insert into storage.buckets (id, name, public)
values ('fotos-mascotas', 'fotos-mascotas', true)
on conflict do nothing;

create policy "fotos_public_view" on storage.objects
  for select using (bucket_id = 'fotos-mascotas');

create policy "fotos_auth_upload" on storage.objects
  for insert with check (
    bucket_id = 'fotos-mascotas' and auth.role() = 'authenticated'
  );

create policy "fotos_owner_delete" on storage.objects
  for delete using (
    bucket_id = 'fotos-mascotas' and auth.uid()::text = (storage.foldername(name))[1]
  );

-- =============================================
-- REALTIME: habilitar para chat
-- =============================================
alter publication supabase_realtime add table mensajes;
alter publication supabase_realtime add table coincidencias;
