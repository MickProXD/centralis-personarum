# Funciones edge propuestas (lote 1 de seguridad)

Aquí van versiones nuevas de funciones edge de Supabase que **todavía no están publicadas**.
Se publican solo con el sí de Marco, y reemplazan a la versión que hoy corre en producción.

- `push-enviar/` (23-dic-2026): limita quién puede mandar avisos push, a quién y a qué
  enlace. Explicación completa al inicio de `index.ts`.
  - Prueba de las reglas: `node --experimental-strip-types push-enviar/validar.test.mjs`
  - 25-dic-2026: ajustada a los avisos de Tickets de TI (cualquiera avisa a Dirección; el
    responsable de un ticket avisa a quien lo levantó).
  - Para publicarla se suben juntos `index.ts` y `validar.ts`.
