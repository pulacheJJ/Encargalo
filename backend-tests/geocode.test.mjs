import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolveDistrict } from '../supabase/functions/geocode/resolve.ts';

// Catálogo real que el selector de la app usa (assets/locations/peru.json).
const catalog = JSON.parse(await readFile(new URL('../assets/locations/peru.json', import.meta.url), 'utf8'));
const rows = catalog.locations.filter(l => l.region === 'Piura');

test('Geocodificación: los 65 distritos de Piura se resuelven por código con consultas distintas', () => {
  assert.equal(rows.length, 65);
  const queries = rows.map(row => {
    const result = resolveDistrict(rows, { code: row.code });
    assert.equal(result.ok, true, row.district);
    return result.query;
  });
  assert.equal(new Set(queries).size, 65);
  assert.ok(queries.every(q => q.endsWith('Piura, Perú')));
});

test('Geocodificación: homónimos se distinguen por provincia cuando llega el código', () => {
  const morropon = resolveDistrict(rows, { code: '200406' });
  const sullana = resolveDistrict(rows, { code: '200608' });
  assert.equal(morropon.query, 'Salitral, Morropón, Piura, Perú');
  assert.equal(sullana.query, 'Salitral, Sullana, Piura, Perú');
});

test('Geocodificación: la forma antigua q sigue funcionando para los diez distritos previos', () => {
  const legacy = ['Piura', 'Castilla', 'Catacaos', 'Veintiséis de Octubre', 'La Arena', 'La Unión', 'Cura Mori', 'El Tallán', 'Las Lomas', 'Tambogrande'];
  for (const name of legacy) {
    const result = resolveDistrict(rows, { q: `${name}, Piura, Perú` });
    assert.equal(result.ok, true, name);
  }
  // "Tambo Grande" (catálogo) y "Tambogrande" (lista antigua) son el mismo distrito.
  assert.equal(resolveDistrict(rows, { q: 'Tambo Grande, Piura, Perú' }).query, resolveDistrict(rows, { q: 'Tambogrande, Piura, Perú' }).query);
  assert.equal(resolveDistrict(rows, { q: 'veintiseis de octubre, piura, peru' }).ok, true);
});

test('Geocodificación: nombre ambiguo, dirección privada y código inválido se rechazan con 400', () => {
  for (const input of [
    { q: 'Salitral, Piura, Perú' },
    { q: 'Av. Grau 123, Piura, Perú' },
    { q: 'Lima, Piura, Perú' },
    { q: '' },
    { code: '150101' },
    { code: '999999' },
    {},
  ]) {
    const result = resolveDistrict(rows, input);
    assert.equal(result.ok, false, JSON.stringify(input));
    assert.equal(result.status, 400);
    assert.ok(result.error.length > 0);
  }
  // Un código válido prevalece sobre un texto contradictorio y no se mezcla con él.
  assert.equal(resolveDistrict(rows, { code: '200608', q: 'Castilla, Piura, Perú' }).query, 'Salitral, Sullana, Piura, Perú');
});
