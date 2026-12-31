// Local fake-event tests for guard.js. Run: node selftest.js
//
// Acceptance scenarios (see /tmp/opencode/subagent-guard-task.md):
//   S1 error -> shell blocked
//   S2 error -> subagent allowed (does NOT release by itself)
//   S3 error -> subagent -> error again: still locked, failCount === 2
//   S4 error -> subagent -> completed: released, following shell allowed
//   S5 normal completion: never locked
import assert from "node:assert/strict"
import { createGuard, parseSyntheticState, summarizeFailureReason } from "./guard.js"

const SESSION = "ses_parent"
const CHILD = "ses_child"
const EXEMPT_PHRASES = [
  "这个不用派子代理",
  "你自己做吧",
  "关掉守卫",
  "解除守卫",
  "guard off",
]

// Phrases the block message must NOT push the model toward.
const FORBIDDEN_GUIDANCE = ["stop and report", "ask the user to decide", "dispatch only one", "do it yourself"]

// The block message is English-only; any CJK means a stale Chinese string leaked in.
const CJK = /[\u4e00-\u9fff]/

function synthetic(state, body = "boom", metadata = {}) {
  return {
    sessionID: SESSION,
    text:
      `<background-result kind="subagent" sessionID="${CHILD}" state="${state}" description="demo task">\n` +
      `${body}\n</background-result>`,
    metadata: { source: "subagent", state, childID: CHILD, agent: "General", ...metadata },
  }
}

function make(overrides = {}) {
  let clock = 1_000_000
  const events = []
  const guard = createGuard({
    log: (event, data) => events.push([event, data]),
    now: () => clock,
    ...overrides,
  })
  return {
    guard,
    events,
    advance: (ms) => {
      clock += ms
    },
  }
}

function promptEvent(text) {
  return { sessionID: SESSION, prompt: { text } }
}

const tests = []
function test(name, fn) {
  tests.push([name, fn])
}

test("parseSyntheticState extracts state", () => {
  assert.equal(parseSyntheticState('<background-result state="cancelled">'), "cancelled")
  assert.equal(parseSyntheticState("no state here"), "")
})

test("summarizeFailureReason prefers explicit error field, then body", () => {
  assert.equal(
    summarizeFailureReason({ error: "Free usage limit reached" }, "", {}),
    "Free usage limit reached",
  )
  assert.match(
    summarizeFailureReason(synthetic("error", "rate limit exceeded"), synthetic("error", "rate limit exceeded").text, {}),
    /rate limit exceeded/,
  )
})

// ---------------------------------------------------------------------------
// S1: error -> shell blocked
// ---------------------------------------------------------------------------
test("S1 error result arms; shell/read/execute/edit blocked", () => {
  const { guard, events } = make()
  assert.equal(guard.onSynthetic(synthetic("error", "Free usage limit reached")), true)
  assert.equal(guard.armedCount(), 1)

  const blocked = guard.checkTool({ tool: "shell", sessionID: SESSION })
  assert.equal(blocked.action, "block")
  assert.match(blocked.message, /state=error/)
  assert.match(blocked.message, /failure #1/i)
  assert.match(blocked.message, /Free usage limit reached/)
  assert.match(blocked.message, /fix the prompt/)
  assert.match(blocked.message, /parallelism/)
  assert.match(blocked.message, /completed\/idle\/output/)
  assert.ok(!CJK.test(blocked.message), "block message must contain no CJK")
  assert.match(blocked.message, /same provider\+account/)
  assert.match(blocked.message, /retry the SAME session\/model in place/)
  assert.match(blocked.message, /switch provider\/model only for a cross-provider setup/i)
  assert.match(blocked.message, /Never lower parallelism or take over/)
  assert.match(blocked.message, /429/)
  assert.match(blocked.message, /handoff/)
  assert.match(blocked.message, /New package: new subagent without a sessionID/)
  assert.match(blocked.message, /sessionID only continues the same package/)
  assert.ok(blocked.message.length < 950, `block message too long: ${blocked.message.length}`)
  for (const phrase of FORBIDDEN_GUIDANCE) {
    assert.ok(!blocked.message.includes(phrase), `block message must not contain: ${phrase}`)
  }
  assert.ok(events.some(([e]) => e === "arm"))

  assert.equal(guard.checkTool({ tool: "read", sessionID: SESSION }).action, "block")
  assert.equal(guard.checkTool({ tool: "execute", sessionID: SESSION }).action, "block")
  assert.equal(guard.checkTool({ tool: "edit", sessionID: SESSION }).action, "block")
  assert.equal(guard.checkTool({ tool: "write", sessionID: SESSION }).action, "block")
  assert.equal(guard.checkTool({ tool: "question", sessionID: SESSION }).action, "allow")
})

// ---------------------------------------------------------------------------
// S2: error -> subagent allowed, but the call alone does NOT release
// ---------------------------------------------------------------------------
test("S2 subagent is allowed while armed and does not release by itself", () => {
  const { guard, events } = make()
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.checkTool({ tool: "subagent", sessionID: SESSION }).action, "allow")
  assert.equal(guard.armedCount(), 1, "calling subagent must keep the guard armed")
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")
  assert.ok(!events.some(([e]) => e === "disarm"))
})

// ---------------------------------------------------------------------------
// S3: error -> subagent -> error: still locked, failCount 2
// ---------------------------------------------------------------------------
test("S3 a second failure keeps the lock and counts as failure 2", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error", "Free usage limit reached"))
  assert.equal(guard.checkTool({ tool: "subagent", sessionID: SESSION }).action, "allow")
  assert.equal(guard.onSynthetic(synthetic("error", "rate limit still exceeded")), true)

  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.armedEntry(SESSION).failCount, 2)

  const blocked = guard.checkTool({ tool: "shell", sessionID: SESSION })
  assert.equal(blocked.action, "block")
  assert.match(blocked.message, /failure #2/i)
  assert.match(blocked.message, /rate limit still exceeded/)
  assert.match(guard.systemFor(SESSION), /failCount="2"/)
})

// ---------------------------------------------------------------------------
// S4: error -> subagent -> completed: released, following shell allowed
// ---------------------------------------------------------------------------
test("S4 a successful subagent releases the lock", () => {
  const { guard, events } = make()
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.checkTool({ tool: "subagent", sessionID: SESSION }).action, "allow")
  assert.equal(guard.armedCount(), 1)

  assert.equal(guard.onSynthetic(synthetic("completed", "all good")), true)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.equal(guard.systemFor(SESSION), "")
  assert.ok(events.some(([e, d]) => e === "disarm" && /succeeded/.test(d.reason)))
})

test("S4b idle counts as success; running does not release", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.onSynthetic(synthetic("running", "still working")), false)
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.onSynthetic(synthetic("idle", "done")), true)
  assert.equal(guard.armedCount(), 0)
})

test("S4c a state-less result with output counts as success and releases", () => {
  const { guard, events } = make()
  guard.onSynthetic(synthetic("error"))
  const stateLess = {
    sessionID: SESSION,
    text:
      `<background-result kind="subagent" sessionID="${CHILD}" description="demo task">\n` +
      `final answer from the retried child\n</background-result>`,
    metadata: { source: "subagent", childID: CHILD },
  }
  assert.equal(guard.onSynthetic(stateLess), true)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.ok(events.some(([e, d]) => e === "disarm" && /output/.test(d.reason)))
})

test("S4d a state-less result with no output does not release", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error"))
  const empty = {
    sessionID: SESSION,
    text: `<background-result kind="subagent" sessionID="${CHILD}">\n  \n</background-result>`,
    metadata: { source: "subagent", childID: CHILD },
  }
  assert.equal(guard.onSynthetic(empty), false)
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")
})

// ---------------------------------------------------------------------------
// S5: normal completion -> never locked
// ---------------------------------------------------------------------------
test("S5 normal completion never locks the session", () => {
  const { guard } = make()
  assert.equal(guard.onSynthetic(synthetic("completed", "all good")), false)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.equal(guard.checkTool({ tool: "edit", sessionID: SESSION }).action, "allow")
  assert.equal(guard.systemFor(SESSION), "")
})

test("cancelled does NOT arm by default", () => {
  const { guard } = make()
  assert.equal(guard.onSynthetic(synthetic("cancelled", "Subagent cancelled")), false)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
})

test("states containing cancelled never arm: cancelled ignored, error arms, completed disarms", () => {
  const { guard, events } = make({ states: ["error", "cancelled"] })
  assert.equal(guard.onSynthetic(synthetic("cancelled", "Subagent cancelled")), false)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.equal(guard.checkTool({ tool: "read", sessionID: SESSION }).action, "allow")
  assert.equal(guard.systemFor(SESSION), "")
  assert.ok(!events.some(([e]) => e === "arm"), "cancelled must never log arm")

  assert.equal(guard.onSynthetic(synthetic("error", "rate limit")), true)
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")

  assert.equal(guard.onSynthetic(synthetic("completed", "all good")), true)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
})

test("cancelled releases an armed guard so the main session is not blocked", () => {
  const { guard, events } = make({ states: ["error", "cancelled"] })
  assert.equal(guard.onSynthetic(synthetic("error", "boom")), true)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")

  assert.equal(guard.onSynthetic(synthetic("cancelled", "Subagent cancelled")), true)
  assert.equal(guard.armedCount(), 0)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.equal(guard.systemFor(SESSION), "")
  assert.ok(events.some(([e, d]) => e === "disarm" && d.state === "error" && /cancelled/.test(d.reason)))
})

test("balance/auth failures also arm (same-account retry, switch only for cross-provider)", () => {
  const { guard } = make()
  assert.equal(
    guard.onSynthetic(synthetic("error", "insufficient balance: please recharge")),
    true,
  )
  assert.equal(guard.armedCount(), 1)
  const blocked = guard.checkTool({ tool: "shell", sessionID: SESSION })
  assert.match(blocked.message, /insufficient balance/)
  assert.match(blocked.message, /same provider\+account/)
  assert.match(blocked.message, /retry the SAME session\/model in place/)
  assert.match(blocked.message, /switch provider\/model only for a cross-provider setup/i)
  assert.match(blocked.message, /Never lower parallelism or take over/)
  assert.match(blocked.message, /never kill a running subagent/)
  assert.match(blocked.message, /handoff/)
  assert.match(blocked.message, /New package: new subagent without a sessionID/)
  assert.ok(!CJK.test(blocked.message))
})

test("non-subagent synthetic events are ignored", () => {
  const { guard } = make()
  assert.equal(
    guard.onSynthetic({ sessionID: SESSION, text: "hello", metadata: { source: "plugin" } }),
    false,
  )
  assert.equal(guard.armedCount(), 0)
})

test("timeout fails open and disarms; a later failure restarts the count", () => {
  const { guard, advance } = make({ timeoutMs: 1000 })
  guard.onSynthetic(synthetic("error"))
  advance(1001)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.equal(guard.armedCount(), 0)
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.armedEntry(SESSION).failCount, 1)
})

test("ordinary user prompt ('继续') does NOT release the guard", () => {
  const { guard, events } = make()
  guard.onSynthetic(synthetic("error"))
  guard.onPrompt(promptEvent("继续"))
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")
  assert.ok(events.some(([e]) => e === "prompt-keep-armed"))
})

test("empty prompt also keeps the guard armed", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error"))
  guard.onPrompt({ sessionID: SESSION, prompt: {} })
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.checkTool({ tool: "read", sessionID: SESSION }).action, "block")
})

test("each explicit exemption phrase releases the guard", () => {
  for (const phrase of EXEMPT_PHRASES) {
    const { guard } = make()
    guard.onSynthetic(synthetic("error"))
    guard.onPrompt(promptEvent(`那这次${phrase}，别管了`))
    assert.equal(guard.armedCount(), 0, `phrase failed to disarm: ${phrase}`)
    assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  }
})

test("exemption for another session does not release this one", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error"))
  guard.onPrompt({ sessionID: "ses_other", prompt: { text: "你自己做" } })
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")
})

test("other sessions are never affected", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.checkTool({ tool: "shell", sessionID: "ses_other" }).action, "allow")
  assert.equal(guard.armedCount(), 1)
})

test("question is allowed by default and does not disarm", () => {
  const { guard } = make()
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.checkTool({ tool: "question", sessionID: SESSION }).action, "allow")
  assert.equal(guard.armedCount(), 1)
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")
})

test("custom allow list replaces the default (compress allowed, question blocked)", () => {
  const { guard } = make({ allow: ["subagent", "compress"] })
  guard.onSynthetic(synthetic("error"))
  assert.equal(guard.checkTool({ tool: "compress", sessionID: SESSION }).action, "allow")
  assert.equal(guard.checkTool({ tool: "question", sessionID: SESSION }).action, "block")
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")
})

test("kill switch fails open and clears state", () => {
  let disabled = false
  const { guard } = make({ isDisabled: () => disabled })
  guard.onSynthetic(synthetic("error"))
  disabled = true
  assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")
  assert.equal(guard.armedCount(), 0)
})

test("system reminder lists fail count, guidance and exemption phrases", () => {
  const { guard } = make()
  assert.equal(guard.systemFor(SESSION), "")
  guard.onSynthetic(synthetic("error"))
  const text = guard.systemFor(SESSION)
  assert.match(text, /subagent-guard/)
  assert.match(text, /subagent/)
  assert.match(text, /question/)
  assert.match(text, /failCount="1"/)
  assert.match(text, /same provider\+account/)
  assert.match(text, /retry the SAME session\/model in place/)
  assert.match(text, /429/)
  assert.match(text, /handoff/)
  assert.match(text, /New package: new subagent without a sessionID/)
  assert.match(text, /guard off/)
  assert.match(text, /continue/)
  assert.ok(!CJK.test(text), "system reminder must contain no CJK")
  for (const phrase of FORBIDDEN_GUIDANCE) {
    assert.ok(!text.includes(phrase), `system reminder must not contain: ${phrase}`)
  }
})

test("string exemptPatterns from JSON config work (including case-insensitive guard off)", () => {
  const { guard } = make({ exemptPatterns: ["不用派子代理", "guard\\s*off"] })
  guard.onSynthetic(synthetic("error"))
  guard.onPrompt(promptEvent("please GUARD OFF now"))
  assert.equal(guard.armedCount(), 0)
})

test("malformed events fail open", () => {
  const { guard } = make()
  assert.equal(guard.checkTool(null).action, "allow")
  assert.equal(guard.checkTool({}).action, "allow")
  assert.equal(guard.onSynthetic(undefined), false)
  assert.equal(guard.onPrompt({}), undefined)
  assert.equal(guard.onPrompt(null), undefined)
})

let failed = 0
for (const [name, fn] of tests) {
  try {
    fn()
    console.log(`PASS ${name}`)
  } catch (error) {
    failed += 1
    console.error(`FAIL ${name}`)
    console.error(error)
  }
}
console.log(`\n${tests.length - failed}/${tests.length} passed`)
process.exit(failed === 0 ? 0 : 1)
