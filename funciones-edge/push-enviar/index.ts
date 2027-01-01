// push-enviar — Fase 1 del plan de app móvil (22-dic-2026): manda una notificación push real
// (del sistema operativo) a uno o varios usuarios, con el protocolo estándar Web Push (VAPID).
//
// VERSIÓN PROPUESTA EN EL LOTE 1 DE SEGURIDAD (23-dic-2026), SIN PUBLICAR.
// La versión publicada el 22-dic dejaba que CUALQUIER cuenta con sesión (un chofer, limpieza…)
// mandara un aviso con título, texto y enlace libres a hasta 200 personas. Con eso alguien
// podía mandar a toda la empresa un aviso "de Bio-centralis" que abriera una página falsa.
// Su propio comentario ya lo dejaba como pendiente. Esta versión cierra eso así:
//   1) A quién puede mandar cada quien (se filtra la lista; lo que no cabe, no se manda):
//      - Dirección o RH: a cualquier cuenta activa (avisos de tickets aprobados, etc.).
//      - Cualquier cuenta: a Dirección (aviso de "Nuevo ticket de TI", función
//        personas_direccion_activa).
//      - Quien tiene Bandeja de Monitoreo: a las personas asignables como responsables de un
//        hallazgo (aviso "Hallazgo asignado", función personas_asignables_hallazgo).
//      - El responsable de un ticket de TI: a quien lo levantó (aviso "Tu ticket ya fue
//        atendido").
//      Son justo los usos que tiene hoy la app (actualizado 25-dic-2026 con Tickets de TI).
//   2) A quién: solo ids válidos, sin repetidos, máximo 50, y solo cuentas activas.
//   3) El enlace solo puede ser una pantalla de la app ("#bandeja") o el inicio ("./").
//   4) Título y texto sin caracteres de control y con largo máximo.
//   5) Queda en el registro de la función quién mandó, a cuántos y el título.
// Lo que hace la app hoy (enviarPush al asignar un hallazgo) sigue funcionando igual.
import { createClient } from "jsr:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";
import { limpiarDestinatarios, limpiarDestino, limpiarTexto } from "./validar.ts";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const j = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    if (req.method !== "POST") return j({ error: "Método no permitido" }, 405);

    const vapidPublic = Deno.env.get("VAPID_PUBLIC_KEY");
    const vapidPrivate = Deno.env.get("VAPID_PRIVATE_KEY");
    if (!vapidPublic || !vapidPrivate) {
      return j({ error: "Llaves VAPID todavía no configuradas en los secrets del proyecto" }, 500);
    }
    webpush.setVapidDetails("mailto:soporte@bioambientalistik.mx", vapidPublic, vapidPrivate);

    const jwt = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
    const url = Deno.env.get("SUPABASE_URL")!;
    // "caller" actúa con la sesión de quien llama: las funciones de rol (is_rh_or_direccion,
    // is_bandeja_role…) responden por ESA persona, igual que en el resto de la app.
    const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: `Bearer ${jwt}` } } });
    const { data: u } = await caller.auth.getUser();
    if (!u?.user) return j({ error: "No autenticado" }, 401);

    // 1) ¿Quién llama? (las respuestas son sobre la persona de la sesión)
    const [{ data: esRhDir }, { data: esBandeja }] = await Promise.all([
      caller.rpc("is_rh_or_direccion"),
      caller.rpc("is_bandeja_role"),
    ]);

    // 2) Limpieza de lo que llega.
    const body = await req.json().catch(() => ({}));
    let userIds = limpiarDestinatarios(body.user_ids);
    const titulo = limpiarTexto(body.titulo, 120);
    const cuerpo = limpiarTexto(body.cuerpo, 300);
    const urlDestino = limpiarDestino(body.url);
    if (!userIds.length || !titulo) return j({ error: "Faltan user_ids o título" }, 400);

    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

    // Solo cuentas activas.
    const { data: activos, error: actErr } = await admin.from("profiles").select("id").in("id", userIds).eq("activo", true);
    if (actErr) return j({ error: actErr.message }, 500);
    const setActivos = new Set((activos ?? []).map((p: { id: string }) => p.id));
    userIds = userIds.filter((id) => setActivos.has(id));

    // Si no es RH/Dirección, solo a quien le corresponde según los usos de la app (ver arriba).
    if (!esRhDir) {
      const permitidos = new Set<string>();
      const { data: dir, error: dirErr } = await caller.rpc("personas_direccion_activa");
      if (dirErr) return j({ error: dirErr.message }, 500);
      (dir ?? []).forEach((p: { id: string }) => permitidos.add(p.id));
      if (esBandeja) {
        const { data: asignables, error: asErr } = await caller.rpc("personas_asignables_hallazgo");
        if (asErr) return j({ error: asErr.message }, 500);
        (asignables ?? []).forEach((p: { id: string }) => permitidos.add(p.id));
      }
      const { data: tickets, error: tErr } = await admin.from("tickets_ti").select("solicitado_por").eq("responsable_id", u.user.id);
      if (tErr) return j({ error: tErr.message }, 500);
      (tickets ?? []).forEach((t: { solicitado_por: string }) => permitidos.add(t.solicitado_por));
      userIds = userIds.filter((id) => permitidos.has(id));
    }
    if (!userIds.length) return j({ ok: true, enviados: 0, fallidos: 0, suscripciones_limpiadas: 0 });

    const { data: subs, error: subsErr } = await admin.from("push_subscripciones").select("id,endpoint,p256dh,auth").in("user_id", userIds);
    if (subsErr) return j({ error: subsErr.message }, 500);

    // 5) Registro de quién mandó (se ve en los logs de la función en Supabase).
    console.log(JSON.stringify({ evento: "push_enviar", remitente: u.user.id, destinatarios: userIds.length, titulo }));

    const payload = JSON.stringify({ titulo, cuerpo, url: urlDestino });
    let enviados = 0, fallidos = 0;
    const vencidas: string[] = [];
    await Promise.all((subs ?? []).map(async (s) => {
      try {
        await webpush.sendNotification(
          { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
          payload,
        );
        enviados++;
      } catch (e) {
        fallidos++;
        // 404/410: el navegador invalidó esa suscripción (desinstaló, borró datos, etc.) — se limpia.
        const status = (e as { statusCode?: number })?.statusCode;
        if (status === 404 || status === 410) vencidas.push(s.id);
      }
    }));
    if (vencidas.length) await admin.from("push_subscripciones").delete().in("id", vencidas);

    return j({ ok: true, enviados, fallidos, suscripciones_limpiadas: vencidas.length });
  } catch (e) {
    return j({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
