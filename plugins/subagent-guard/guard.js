// Pure guard logic for the subagent-guard plugin.
// No imports and no side effects: index.js wires it to OpenCode hooks and
// selftest.js drives it with fake events.

const DEFAULT_STATES = ["error"];
// A subagent cancelled by the user must never arm the guard or block the main
// session, even if a config lists it. It is dropped when states are normalized
// and handled defensively again in onSynthetic.
const IGNORED_STATES = new Set(["cancelled"]);
const DEFAULT_ALLOW = ["subagent", "question"];
const DEFAULT_TIMEOUT_MS = 15 * 60 * 1000;

// A subagent result in one of these states counts as a successful retry and
// is the ONLY subagent outcome that releases an armed guard. Merely calling
// the subagent tool again never releases it.
const SUCCESS_STATES = new Set(["completed", "idle", "success"]);

// Only an explicit exemption from the user releases the guard. A plain
// "continue" must NOT release it: the failure result is a synthetic message, so
// the sequence is failure -> arm -> user says "continue" -> prompt hook; if that
// hook disarmed, the first tool call would already be unguarded.
const DEFAULT_EXEMPT_PATTERNS = [
  /不用派子代理/,
  /你自己做/,
  /关掉守卫/,
  /解除守卫/,
  /guard\s*off/i,
];

// Failures mentioning balance/auth must arm too: the guard must stay armed so
// the block message can tell the model to classify the failure first. For
// same-account balance/auth errors the correct next step is retrying the same
// session/model in place, NOT switching provider/model (only a cross-provider
// setup, a daily limit, or a user-confirmed exhausted quota justifies that).
// Callers may still pass explicit skipArmPatterns to opt out for a session;
// the default is therefore empty.
const DEFAULT_SKIP_ARM_PATTERNS = [];

export function parseSyntheticState(text) {
  const match = /state="([A-Za-z]+)"/.exec(typeof text === "string" ? text : "");
  return match ? match[1].toLowerCase() : "";
}

function cleanSummary(value) {
  const cleaned = String(value).replace(/\s+/g, " ").trim();
  return cleaned.length > 240 ? `${cleaned.slice(0, 240)}…` : cleaned;
}

/** Body of a <background-result> message with tags stripped. */
function extractBody(text) {
  const source = typeof text === "string" ? text : "";
  const bodyMatch = /<background-result[^>]*>([\s\S]*?)<\/background-result>/.exec(source);
  return (bodyMatch ? bodyMatch[1] : source).replace(/<[^>]+>/g, " ").trim();
}

/**
 * Best-effort one-line summary of why a subagent failed, taken from explicit
 * error/reason/message fields first and then from the background-result body.
 */
export function summarizeFailureReason(data, text, metadata) {
  const candidates = [
    metadata && metadata.error,
    metadata && metadata.reason,
    metadata && metadata.message,
    data && data.error,
    data && data.reason,
    data && data.message,
  ];
  for (const candidate of candidates) {
    if (typeof candidate === "string" && candidate.trim()) return cleanSummary(candidate);
  }
  const body = extractBody(text);
  const cleaned = cleanSummary(body);
  if (cleaned) return cleaned;
  const description =
    (data && typeof data.description === "string" && data.description) ||
    (metadata && typeof metadata.description === "string" && metadata.description) ||
    "";
  return cleanSummary(description);
}

export function createGuard(options = {}) {
  const configuredStates = Array.isArray(options.states) ? options.states : DEFAULT_STATES;
  const states = configuredStates
    .map((state) => String(state).trim().toLowerCase())
    .filter((state) => state && !IGNORED_STATES.has(state));
  const allow = Array.isArray(options.allow) ? options.allow : DEFAULT_ALLOW;
  const timeoutMs =
    typeof options.timeoutMs === "number" && options.timeoutMs > 0
      ? options.timeoutMs
      : DEFAULT_TIMEOUT_MS;
  const skipArmPatterns = (Array.isArray(options.skipArmPatterns)
    ? options.skipArmPatterns
    : DEFAULT_SKIP_ARM_PATTERNS
  ).map((pattern) => (pattern instanceof RegExp ? pattern : new RegExp(pattern, "i")));
  const exemptPatterns = (Array.isArray(options.exemptPatterns)
    ? options.exemptPatterns
    : DEFAULT_EXEMPT_PATTERNS
  ).map((pattern) => (pattern instanceof RegExp ? pattern : new RegExp(pattern, "i")));

  const now = typeof options.now === "function" ? options.now : () => Date.now();
  const log = typeof options.log === "function" ? options.log : () => {};
  const isDisabled = typeof options.isDisabled === "function" ? options.isDisabled : () => false;

  /** @type {Map<string, {state: string, at: number, childID?: string, description?: string, failCount: number, reason?: string}>} */
  const armed = new Map();

  function forget(sessionID, reason) {
    const entry = armed.get(sessionID);
    if (!entry) return;
    armed.delete(sessionID);
    log("disarm", {
      sessionID,
      reason,
      state: entry.state,
      childID: entry.childID,
      failCount: entry.failCount,
    });
  }

  function arm(sessionID, entry) {
    armed.set(sessionID, entry);
    log("arm", {
      sessionID,
      state: entry.state,
      childID: entry.childID,
      description: entry.description,
      failCount: entry.failCount,
      reason: entry.reason,
    });
  }

  /**
   * Feed a session.synthetic event payload.
   * Background subagent results look like:
   *   <background-result kind="subagent" sessionID="ses_x"
   *     state="error|cancelled|completed|running" description="...">
   *   ...
   *   </background-result>
   * and carry metadata {source:"subagent", state, childID, agent}.
   */
  function onSynthetic(data) {
    if (!data || typeof data !== "object") return false;
    const text = typeof data.text === "string" ? data.text : "";
    const metadata = data.metadata && typeof data.metadata === "object" ? data.metadata : {};
    if (metadata.source !== "subagent" && !text.includes('kind="subagent"')) return false;

    const state = String(metadata.state || parseSyntheticState(text) || "").toLowerCase();
    const sessionID = typeof data.sessionID === "string" ? data.sessionID : "";
    if (!sessionID) return false;

    // User cancellation never arms and never leaves a session blocked: if an
    // earlier failure armed this session, cancellation releases it.
    if (IGNORED_STATES.has(state)) {
      const existing = entryFor(sessionID);
      if (!existing) return false;
      forget(sessionID, `subagent cancelled by user: state=${state}`);
      return true;
    }

    if (states.includes(state)) {
      if (skipArmPatterns.some((pattern) => pattern.test(text))) {
        log("arm-skip", {
          sessionID,
          state,
          reason: "skipArmPatterns matched the failure body",
        });
        return false;
      }
      // entryFor() drops an expired entry, so a failure after the timeout
      // starts a fresh count at 1; a retry failure while still armed
      // increments the existing count.
      const existing = entryFor(sessionID);
      const reason = summarizeFailureReason(data, text, metadata);
      arm(sessionID, {
        state,
        at: now(),
        childID: typeof metadata.childID === "string" ? metadata.childID : undefined,
        description:
          typeof data.description === "string"
            ? data.description
            : typeof metadata.description === "string"
              ? metadata.description
              : undefined,
        failCount: existing ? existing.failCount + 1 : 1,
        reason: reason || (existing ? existing.reason : undefined) || undefined,
      });
      return true;
    }

    // Success is the only subagent outcome that releases an armed guard in the
    // normal flow (cancellation is handled above). Other non-failure states
    // (e.g. running) leave any armed entry untouched.
    if (SUCCESS_STATES.has(state)) {
      const existing = entryFor(sessionID);
      if (!existing) return false;
      forget(sessionID, `subagent succeeded: state=${state}`);
      return true;
    }

    // The task treats a non-error result "with output" as a success even when
    // the harness omits the state attribute. Without this fallback such a
    // result would leave the guard locked until the 15-minute timeout. An
    // explicit non-success state (running; cancelled returned earlier) never
    // reaches here.
    if (!state && extractBody(text)) {
      const existing = entryFor(sessionID);
      if (!existing) return false;
      forget(sessionID, "subagent succeeded: output without an error state");
      return true;
    }

    return false;
  }

  /**
   * A user prompt does NOT release the guard by default. The "subagent failed
   * -> user says continue -> main session investigates by itself" sequence is
   * exactly what this guard exists to stop, so only an explicit exemption
   * phrase releases it.
   *
   * Synthetic messages never run the prompt hook, so a background result can
   * not release its own guard.
   */
  function onPrompt(event) {
    const sessionID = event && typeof event.sessionID === "string" ? event.sessionID : "";
    if (!sessionID) return;
    if (!armed.has(sessionID)) return;

    const prompt = event && event.prompt && typeof event.prompt === "object" ? event.prompt : {};
    const text =
      typeof prompt.text === "string"
        ? prompt.text
        : typeof event.text === "string"
          ? event.text
          : "";

    const matched = exemptPatterns.find((pattern) => pattern.test(text));
    if (matched) {
      forget(sessionID, `explicit user exemption: ${matched}`);
      return;
    }

    log("prompt-keep-armed", {
      sessionID,
      textLength: text.length,
      reason: "ordinary user prompt does not release the guard",
    });
  }

  function entryFor(sessionID) {
    const entry = armed.get(sessionID);
    if (!entry) return undefined;
    if (now() - entry.at > timeoutMs) {
      forget(sessionID, "timeout");
      return undefined;
    }
    return entry;
  }

  function failCountOf(entry) {
    return typeof entry.failCount === "number" && entry.failCount > 0 ? entry.failCount : 1;
  }

  function reasonSummaryOf(entry) {
    return entry.reason || entry.description || entry.state || "unknown";
  }

  // Positive guidance only: name the correct next options directly.
  // Balance/quota errors are classified first: same provider, same account and
  // a parent that can still answer means a transient failure, so retry the
  // same session/model in place. Switching provider/model is only correct for
  // a cross-provider setup, a daily limit, or a user-confirmed exhausted quota.
  const CORRECT_NEXT_STEP =
    "Next step by cause: same provider+account and the parent still answers = transient, so retry the SAME session/model in place; " +
    "switch provider/model only for a cross-provider setup, a daily limit, or user-confirmed empty quota. Never lower parallelism or take over. " +
    "429: back off, reduce NEW dispatches only; never kill a running subagent — ask for a handoff, start a new one. " +
    "Misread: fix the prompt; tool/env error: change method. " +
    "New package: new subagent without a sessionID; a sessionID only continues the same package.";

  const RELEASE_CONDITION =
    "Unlock only on a successful result (completed/idle/output), cancellation (cancelled), or explicit exemption; failures increment; ordinary messages incl. \"continue\" don't unlock.";

  const EXEMPTION_HINT =
    "Exemption: \"guard off\"/exemptPatterns, or OPENCODE_SUBAGENT_GUARD=off / subagent-guard.disabled.";

  // Keep the dynamic failure reason short so the whole block stays scannable.
  const REASON_MAX = 140;
  function shortReason(value) {
    const text = String(value || "unknown").replace(/\s+/g, " ").trim() || "unknown";
    return text.length > REASON_MAX ? `${text.slice(0, REASON_MAX)}…` : text;
  }

  /**
   * Decide whether a tool call may run.
   * Returns {action:"allow"} or {action:"block", message, entry}.
   * The caller (index.js) throws an Error on "block"; throwing here would make
   * the pure logic harder to unit test.
   * Calling an allowed tool (including subagent) never releases the guard by
   * itself; only a successful subagent result (see onSynthetic) or an
   * explicit user exemption (see onPrompt) releases it.
   */
  function checkTool(event) {
    if (!event || typeof event !== "object" || typeof event.tool !== "string") {
      return { action: "allow" };
    }
    if (isDisabled()) {
      // Kill switch: drop any armed state so it cannot come back later.
      for (const sessionID of [...armed.keys()]) forget(sessionID, "guard disabled");
      return { action: "allow" };
    }
    const sessionID = typeof event.sessionID === "string" ? event.sessionID : "";
    if (!sessionID) return { action: "allow" };

    const entry = entryFor(sessionID);
    if (!entry) return { action: "allow" };

    if (allow.includes(event.tool)) {
      // Staying armed while the retried subagent runs keeps its own tool
      // calls (and any immediate follow-up) honest. Release happens only when
      // a successful subagent result arrives (see onSynthetic).
      return { action: "allow", entry };
    }

    const failCount = failCountOf(entry);
    const reason = shortReason(reasonSummaryOf(entry));
    const childID = entry.childID ? ` child: ${entry.childID}.` : "";
    return {
      action: "block",
      entry,
      message:
        `[subagent-guard] Subagent failure #${failCount} (state=${entry.state}). Reason: ${reason}.${childID} ` +
        `Only subagent/question allowed; ${event.tool} blocked. ` +
        `${CORRECT_NEXT_STEP}` +
        ` ${RELEASE_CONDITION}` +
        ` ${EXEMPTION_HINT}`,
    };
  }

  /** System reminder injected on the next model request while armed. */
  function systemFor(sessionID) {
    if (isDisabled()) return "";
    const entry = entryFor(sessionID);
    if (!entry) return "";
    const failCount = failCountOf(entry);
    const reason = shortReason(reasonSummaryOf(entry));
    return (
      `<subagent-guard state="${entry.state}" failCount="${failCount}">` +
      `Subagent failure #${failCount} (state=${entry.state}). Reason: ${reason}. ` +
      `Only subagent/question allowed; other tools blocked. ` +
      `${CORRECT_NEXT_STEP}` +
      `${RELEASE_CONDITION}` +
      `${EXEMPTION_HINT}` +
      `</subagent-guard>`
    );
  }

  return {
    onSynthetic,
    onPrompt,
    checkTool,
    systemFor,
    armedCount: () => armed.size,
    armedEntry: (sessionID) => entryFor(sessionID),
    _armed: armed,
  };
}