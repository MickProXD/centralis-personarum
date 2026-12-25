// validar.ts — reglas puras (sin red ni base de datos) que usa push-enviar para limpiar lo
// que llega en la petición. Están aparte para poder probarlas solas (ver validar.test.mjs).
// Agregado 23-dic-2026 en el lote 1 de seguridad de Bio-centralis.

// Máximo de personas por aviso. Hoy la app manda 1 (al asignar un hallazgo); 50 deja margen
// para avisos a un equipo sin permitir mandar a toda la empresa de un jalón.
export const MAX_DESTINATARIOS = 50;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Solo ids con forma de UUID, sin repetidos, y como mucho MAX_DESTINATARIOS.
export function limpiarDestinatarios(entrada: unknown): string[] {
  if (!Array.isArray(entrada)) return [];
  const vistos = new Set<string>();
  for (const x of entrada) {
    const id = String(x ?? "").trim().toLowerCase();
    if (UUID.test(id)) vistos.add(id);
    if (vistos.size >= MAX_DESTINATARIOS) break;
  }
  return [...vistos];
}

// Texto del aviso: sin caracteres de control (saltos raros, etc.) y con largo máximo.
export function limpiarTexto(entrada: unknown, max: number): string {
  // deno-lint-ignore no-control-regex
  return String(entrada ?? "").replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}

// El enlace del aviso SOLO puede llevar a una pantalla de la propia app ("#bandeja", etc.)
// o al inicio ("./"). "./miperfil" (como lo manda el recordatorio diario de tickets) se
// convierte en "#miperfil", que es la forma que entiende la app. Cualquier otra cosa (un
// https://... de otro sitio, "javascript:", etc.) se cambia por "./". Así nadie puede usar un
// aviso de Bio-centralis para mandar a alguien a una página falsa.
export function limpiarDestino(entrada: unknown): string {
  const m = /^(?:#|\.\/)([A-Za-z0-9_-]{1,40})$/.exec(String(entrada ?? "").trim());
  return m ? "#" + m[1] : "./";
}
