// Prueba de validar.ts. Correr con:  node --experimental-strip-types validar.test.mjs
import assert from "node:assert/strict";
import { limpiarDestinatarios, limpiarTexto, limpiarDestino, MAX_DESTINATARIOS } from "./validar.ts";

const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

// Destinatarios
assert.deepEqual(limpiarDestinatarios("x"), []);
assert.deepEqual(limpiarDestinatarios([id(1), id(1).toUpperCase(), "no-es-uuid", null]), [id(1)]);
assert.equal(limpiarDestinatarios(Array.from({ length: 300 }, (_, i) => id(i))).length, MAX_DESTINATARIOS);

// Texto
assert.equal(limpiarTexto("Hola\nmundo\u0007", 120), "Hola mundo");
assert.equal(limpiarTexto("a".repeat(500), 120).length, 120);
assert.equal(limpiarTexto(undefined, 10), "");

// Destino: lo que usa la app hoy sigue igual
assert.equal(limpiarDestino("#bandeja"), "#bandeja");
assert.equal(limpiarDestino("./"), "./");
assert.equal(limpiarDestino("./miperfil"), "#miperfil");
// y nada de afuera pasa
for (const malo of ["https://sitio-falso.com", "//sitio-falso.com", "javascript:alert(1)", "./../x", ".//sitio.com", "#a b", "#" + "x".repeat(41), "", null]) {
  assert.equal(limpiarDestino(malo), "./", String(malo));
}
console.log("validar.ts: todas las pruebas pasaron");
