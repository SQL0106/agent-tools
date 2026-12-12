// Fake-event integration probe for the guard's prompt policy.
// Run: node integration.js
// Verifies: arm -> ordinary "continue" -> still blocked -> exemption phrase -> allowed.
import assert from "node:assert/strict"
import { createGuard } from "./guard.js"

const SESSION = "ses_integration"
const logs = []

const guard = createGuard({
  log: (event, data) => logs.push(`${event} ${JSON.stringify(data)}`),
})

const result = {
  sessionID: SESSION,
  text:
    '<background-result kind="subagent" sessionID="ses_child" state="error" description="integration">\n' +
    "Test Token Plan request rate limit exceeded\n" +
    "</background-result>",
  metadata: { source: "subagent", state: "error", childID: "ses_child" },
}

const lines = []
function step(name, value) {
  lines.push(`${name}: ${value}`)
}

const armed = guard.onSynthetic(result)
step("arm(error)", `armed=${guard.armedCount()} accepted=${armed}`)
assert.equal(guard.armedCount(), 1)

step("question while armed", guard.checkTool({ tool: "question", sessionID: SESSION }).action)
assert.equal(guard.checkTool({ tool: "question", sessionID: SESSION }).action, "allow")

const blocked = guard.checkTool({ tool: "shell", sessionID: SESSION })
step("shell while armed", blocked.action)
assert.equal(blocked.action, "block")
assert.ok(!/[\u4e00-\u9fff]/.test(blocked.message), "block message must contain no CJK")
assert.match(blocked.message, /same provider\+account/)
assert.match(blocked.message, /retry the SAME session\/model in place/)
assert.match(blocked.message, /429/)
assert.match(blocked.message, /handoff/)
assert.match(blocked.message, /New package: new subagent without a sessionID/)

guard.onPrompt({ sessionID: SESSION, prompt: { text: "continue" } })
step("prompt 'continue'", `armed=${guard.armedCount()}`)
step("shell after 'continue'", guard.checkTool({ tool: "shell", sessionID: SESSION }).action)
assert.equal(guard.armedCount(), 1)
assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "block")

guard.onPrompt({ sessionID: SESSION, prompt: { text: "stop digging, guard off" } })
step("prompt exemption", `armed=${guard.armedCount()}`)
step("shell after exemption", guard.checkTool({ tool: "shell", sessionID: SESSION }).action)
assert.equal(guard.armedCount(), 0)
assert.equal(guard.checkTool({ tool: "shell", sessionID: SESSION }).action, "allow")

console.log(lines.join("\n"))
console.log("\nlog events:")
for (const line of logs) console.log(`  ${line}`)
console.log("\nINTEGRATION OK")
