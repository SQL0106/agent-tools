import { appendFileSync, existsSync } from "node:fs"
import { Plugin } from "@opencode/plugin"
import { createGuard } from "./guard.js"

const DISABLE_FILE = `${process.env.HOME || "/home/SQL916"}/.config/opencode/subagent-guard.disabled`
const LOG_FILE = `${process.env.HOME || "/home/SQL916"}/.local/share/opencode/log/subagent-guard.log`

function jsonExtra(value) {
  if (value === undefined) return ""
  try {
    return ` ${JSON.stringify(value)}`
  } catch {
    return " (unserializable)"
  }
}

export default Plugin.define({
  id: "subagent-guard",
  async setup(ctx) {
    const options = ctx.options && typeof ctx.options === "object" ? ctx.options : {}
    const debug = options.debug === true
    const configEnabled = options.enabled !== false

    const log = (level, message, extra) => {
      if (level === "debug" && !debug) return
      try {
        appendFileSync(
          LOG_FILE,
          `${new Date().toISOString()} ${level} ${message}${jsonExtra(extra)}\n`,
        )
      } catch {
        // Logging must never break the plugin.
      }
    }

    const guard = createGuard({
      states: options.states,
      allow: options.allow,
      timeoutMs: options.timeoutMs,
      skipArmPatterns: options.skipArmPatterns,
      exemptPatterns: options.exemptPatterns,
      log: (event, data) => log("info", event, data),
      isDisabled: () =>
        !configEnabled ||
        process.env.OPENCODE_SUBAGENT_GUARD === "off" ||
        existsSync(DISABLE_FILE),
    })

    // Arm from the harness' own background-result message. Subagent results are
    // delivered as session.synthetic events carrying
    // {source:"subagent", state:"error"|"cancelled"|"completed", childID}, and
    // are also visible as synthetic inbox items. Cancelled never arms the guard
    // (see guard.js IGNORED_STATES).
    const controller = new AbortController()
    const seenTypes = new Set()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({
          types: [
            "session.synthetic",
            "session.inbox.enqueued",
            "session.inbox.delivered",
          ],
          signal: controller.signal,
        })) {
          try {
            if (debug && !seenTypes.has(event.type)) {
              seenTypes.add(event.type)
              log("debug", "event-received", { type: event.type })
            }
            if (event.type === "session.synthetic") {
              guard.onSynthetic(event.data)
            } else if (
              event.type === "session.inbox.enqueued" ||
              event.type === "session.inbox.delivered"
            ) {
              const item = event.data && event.data.item
              if (item && item.type === "synthetic" && item.payload) {
                guard.onSynthetic({
                  sessionID: event.data.sessionID,
                  text: item.payload.text,
                  description: item.payload.description,
                  metadata: item.payload.metadata,
                })
              }
            }
          } catch (error) {
            log("error", "onSynthetic failed", { message: String(error) })
          }
        }
      } catch (error) {
        if (!controller.signal.aborted) {
          log("error", "event subscription ended", { message: String(error) })
        }
      }
    })()

    // A user prompt does NOT release the guard by default: the failure ->
    // "continue" -> main session investigates sequence is exactly what must be
    // blocked. Only an explicit exemption phrase (configured in guard.js)
    // releases it.
    await ctx.session.hook("prompt", (event) => {
      try {
        guard.onPrompt(event)
      } catch (error) {
        log("error", "onPrompt failed", { message: String(error) })
      }
    })

    // Mechanical block: only the allowlisted tools may run after a failed
    // subagent. Throwing is the documented V2 way to reject a tool call; the
    // model sees this message and can correct itself.
    await ctx.tool.hook("execute.before", (event) => {
      try {
        if (debug) {
          log("debug", "execute.before", {
            tool: event.tool,
            sessionID: event.sessionID,
            codemode: event.codemode,
          })
        }
        const decision = guard.checkTool(event)
        if (decision.action === "block") {
          log("info", "blocked", {
            tool: event.tool,
            sessionID: event.sessionID,
            state: decision.entry && decision.entry.state,
          })
          const error = new Error(decision.message)
          error.name = "SubagentGuardError"
          throw error
        }
      } catch (error) {
        if (error && error.name === "SubagentGuardError") throw error
        // Any internal failure must fail open, never lock the session.
        log("error", "checkTool failed", { message: String(error) })
      }
    })

    // Extra nudge in the assembled request while armed, so the model knows the
    // rule even before it tries a tool.
    await ctx.session.hook("context", (event) => {
      try {
        const text = guard.systemFor(event.sessionID)
        if (text) {
          event.system.push({ type: "text", text })
          log("debug", "injected system reminder", { sessionID: event.sessionID })
        }
      } catch (error) {
        log("error", "systemFor failed", { message: String(error) })
      }
    })

    log("info", "loaded", {
      version: ctx.app && ctx.app.version,
      enabled: configEnabled,
      allow: options.allow || ["subagent", "question"],
      states: options.states || ["error"],
      timeoutMs: options.timeoutMs || 900000,
      debug,
      disableFile: DISABLE_FILE,
    })

    return () => controller.abort()
  },
})