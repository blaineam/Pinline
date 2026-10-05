// Localization catalog completeness for every shipped Pinline target.
// Run: node --test scripts/tests/   (Soren suite `l10n`)
//
// Pinline ships in 9 languages. A key missing from a locale silently falls
// back to English on device, and a translation whose format specifiers
// don't match the source crashes (or garbles) String(format:) at runtime,
// so both are checked for the app, the iMessage extension and PinlineCore.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const LOCALES = ['de', 'es', 'fr', 'it', 'ja', 'ko', 'pt-BR', 'zh-Hans'];
const CATALOGS = [
  'Pinline/Resources/Localizable.xcstrings',
  'PinlineMessages/Resources/Localizable.xcstrings',
  'PinlineCore/Sources/PinlineCore/Resources/Localizable.xcstrings',
];

// %@, %lld, %1$@, %.1f … (ignores the literal %%).
const SPEC = /%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?[@dDiuUxXoOfeEgGcCsSaAp]/g;
function specifiers(s) {
  const clean = s.replaceAll('%%', '');
  return [...clean.matchAll(SPEC)]
    .map((m, i) => `${m[1] ?? i + 1}:${m[0].replace(/^%(\d+\$)?/, '%').replace(/[-+ #0]*\d*(\.\d+)?/, '')}`)
    .sort();
}

// Every leaf stringUnit under a localization (plain or plural/device variations).
function units(entry) {
  if (!entry) return [];
  if (entry.stringUnit) return [entry.stringUnit];
  if (entry.variations) {
    return Object.values(entry.variations).flatMap((byKind) => Object.values(byKind).flatMap(units));
  }
  return [];
}

for (const rel of CATALOGS) {
  const cat = JSON.parse(readFileSync(join(root, rel), 'utf8'));

  test(`${rel}: source language is English`, () => {
    assert.equal(cat.sourceLanguage, 'en');
    assert.ok(Object.keys(cat.strings).length > 0);
  });

  test(`${rel}: no stale keys`, () => {
    const stale = Object.entries(cat.strings)
      .filter(([, v]) => v.extractionState === 'stale').map(([k]) => k);
    assert.deepEqual(stale, [], 'stale keys are no longer referenced by code — remove them');
  });

  for (const locale of LOCALES) {
    test(`${rel}: every key translated in ${locale}`, () => {
      const problems = [];
      for (const [key, v] of Object.entries(cat.strings)) {
        if (v.shouldTranslate === false || key.trim() === '') continue;
        const us = units(v.localizations?.[locale]);
        if (us.length === 0) { problems.push(`missing: ${JSON.stringify(key)}`); continue; }
        for (const u of us) {
          if (u.state !== 'translated') problems.push(`state=${u.state}: ${JSON.stringify(key)}`);
          if (!u.value || !u.value.trim()) problems.push(`empty: ${JSON.stringify(key)}`);
        }
      }
      assert.deepEqual(problems, []);
    });

    test(`${rel}: format specifiers match the source in ${locale}`, () => {
      const problems = [];
      for (const [key, v] of Object.entries(cat.strings)) {
        if (v.shouldTranslate === false) continue;
        const srcUnits = units(v.localizations?.en);
        const src = srcUnits.length ? srcUnits[0].value : key;
        const want = specifiers(src);
        const loc = v.localizations?.[locale];
        if (loc?.stringUnit) {
          const got = specifiers(loc.stringUnit.value ?? '');
          if (JSON.stringify(got) !== JSON.stringify(want)) {
            problems.push(`${JSON.stringify(key)}: ${JSON.stringify(got)} vs ${JSON.stringify(want)}`);
          }
        }
      }
      assert.deepEqual(problems, []);
    });
  }
}
