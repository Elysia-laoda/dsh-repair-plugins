/**
 * dsh-hide-context-rows — host half.
 *
 * Everything happens in the browser half (lib/client.js); this half only exists
 * so the loader has a package entry to apply. It writes one breadcrumb line on
 * activation so a failed client bundle can be told apart from a plugin that
 * never loaded.
 *
 * Breadcrumb goes to `<DSH_HOME>/logs/hide-context-rows.log` (default
 * `~/.dsh/logs/`), next to the other plugin logs — never into the package
 * directory, which should stay a clean checkout.
 *
 * @module dsh-hide-context-rows
 */

import { appendFileSync, mkdirSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

/** Cordis plugin name used by loader diagnostics. */
export const name = 'hide-context-rows'

/** No required services. */
export const inject = []

/** Resolve the DSH home the same way the host does (`DSH_HOME`, else `~/.dsh`). */
function dshHome() {
  const env = process.env.DSH_HOME
  return env && env.trim().length > 0 ? env.trim() : join(homedir(), '.dsh')
}

/** Record one activation breadcrumb; never throw into the loader. */
export function apply() {
  try {
    const dir = join(dshHome(), 'logs')
    mkdirSync(dir, { recursive: true })
    appendFileSync(join(dir, 'hide-context-rows.log'), `${new Date().toISOString()} host-half applied\n`, 'utf8')
  } catch {
    // Diagnostics must never break plugin activation.
  }
}

export default { name, inject, apply }
