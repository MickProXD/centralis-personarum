-- Prueba local (Postgres 16) de los disparadores de las secciones 8 y 11 del lote 1.
-- Se corre sobre un esquema mínimo de prueba (no producción). Resultado 1-ene-2027: 10 de 10 OK.

\set ON_ERROR_STOP 0
insert into profiles values ('00000000-0000-0000-0000-000000000001','supervisor',null),('00000000-0000-0000-0000-000000000002','direccion_ceo',null),('00000000-0000-0000-0000-000000000003','administrativo','00000000-0000-0000-0000-0000000000c3');
insert into permisos_modulo_usuario values ('00000000-0000-0000-0000-000000000003','visita_asistencia','lectura');
insert into personal_foraneo values ('00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-000000000001',null,true,'Juan');
-- Supervisor: entrada de hoy con hora inventada -> hora real
set test.uid='00000000-0000-0000-0000-000000000001';
insert into asistencias(fecha,personal_foraneo_id,tipo,origen,foraneo_nombre,hora_entrada,foraneo_selfie_entrada,foraneo_firma_entrada)
 values ((now() at time zone 'America/Mexico_City')::date,'00000000-0000-0000-0000-0000000000f1','PF','foraneo','Juan','2000-01-01 08:00+00','s','f');
select 'T1 entrada hora real', (hora_entrada > now() - interval '1 minute') ok from asistencias where personal_foraneo_id is not null;
-- Supervisor: entrada de día pasado -> error
insert into asistencias(fecha,personal_foraneo_id,tipo,origen,foraneo_nombre,hora_entrada,foraneo_selfie_entrada,foraneo_firma_entrada)
 values (current_date-10,'00000000-0000-0000-0000-0000000000f1','PF','foraneo','Juan',now(),'s','f');
select 'T2 dia pasado rechazado', count(*)=1 ok from asistencias where personal_foraneo_id is not null;
-- Supervisor: salida, intenta cambiar entrada y poner hora falsa
update asistencias set hora_salida='2000-01-01 18:00+00', hora_entrada='2000-01-01 07:00+00', foraneo_selfie_salida='s2', foraneo_firma_salida='f2', fecha=current_date-3 where personal_foraneo_id is not null;
select 'T3 salida real y entrada intacta', (hora_salida > now()-interval '1 minute' and hora_entrada > now()-interval '1 minute' and fecha=(now() at time zone 'America/Mexico_City')::date) ok from asistencias where personal_foraneo_id is not null;
-- Supervisor: intenta cambiar la salida ya registrada
update asistencias set hora_salida='2000-01-01 23:00+00', foraneo_selfie_salida='otra' where personal_foraneo_id is not null;
select 'T4 salida cerrada', (hora_salida > now()-interval '1 minute' and foraneo_selfie_salida='s2') ok from asistencias where personal_foraneo_id is not null;
-- Direccion: puede corregir
set test.uid='00000000-0000-0000-0000-000000000002';
update asistencias set hora_entrada='2027-01-01 14:00+00' where personal_foraneo_id is not null;
select 'T5 direccion corrige', (hora_entrada='2027-01-01 14:00+00') ok from asistencias where personal_foraneo_id is not null;
-- Visita de colaborador con cuenta sigue igual (seccion 8)
set test.uid='00000000-0000-0000-0000-000000000003';
insert into asistencias(fecha,colaborador_id,tipo,hora_entrada,visita_sitio,visita_foto) values ((now() at time zone 'America/Mexico_City')::date,'00000000-0000-0000-0000-0000000000c3','VI','2000-01-01','SAT','x/1.jpg');
select 'T6 visita sin hora inventada', (hora_entrada is null and origen='autoregistro') ok from asistencias where tipo='VI';
-- Foto: administrativo con permiso visita si puede; supervisor con cupo si puede; otro no
select 'T7 permiso foto visita', asistencias_puede_subir_foto() ok;
set test.uid='00000000-0000-0000-0000-000000000001'; select 'T8 permiso foto supervisor con cupo', asistencias_puede_subir_foto() ok;
set test.uid='00000000-0000-0000-0000-000000000009'; select 'T9 otro sin permiso', not asistencias_puede_subir_foto() ok;
-- Servidor (sin sesion) no pasa por la revision
reset test.uid; update asistencias set hora_entrada='2027-01-01 15:00+00' where personal_foraneo_id is not null;
select 'T10 servidor libre', (hora_entrada='2027-01-01 15:00+00') ok from asistencias where personal_foraneo_id is not null;
