/**
 * dsh-hide-context-rows — host half.
 *
 * Everything happens in the browser half (lib/client.js); this half only exists
 * so the loader has a package entry to apply. It writes one breadcrumb line on
 * activation so a failed client bundle can be told apart from a plugin that
 * never loaded.
 *
 * @module dsh-hide-context-rows
 */

import { appendFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Cordis plugin name used by loader diagnostics. */
export const name = 'hide-context-rows'

/** No required services. */
export const inject = []

/** Record one activation breadcrumb; never throw into the loader. */
export function apply() {
  try {
    const here = dirname(fileURLToPath(import.meta.url))
    appendFileSync(join(here, '..', 'apply.log'), `${new Date().toISOString()} host-half applied\n`, 'utf8')
  } catch {
    // Diagnostics must never break plugin activation.
  }
}

export default { name, inject, apply }
