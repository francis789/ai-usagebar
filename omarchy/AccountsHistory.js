.pragma library

var SESSION_WINDOW_SECS = 18000
var WEEKLY_WINDOW_SECS = 604800
var MAX_ALIASES = 20
var MAX_REJECTED_AUTO_LINKS = 20
var DEFAULT_CHECK_THRESHOLD = 101

function normalizeCheckThreshold(value) {
  if (value === null || value === undefined || String(value).trim() === "") {
    return DEFAULT_CHECK_THRESHOLD
  }
  var num = Number(value)
  if (!isFinite(num)) return DEFAULT_CHECK_THRESHOLD
  return Math.max(0, Math.min(200, Math.round(num)))
}

function formatCountdown(remainingMs) {
  if (!isFinite(remainingMs) || remainingMs <= 0) return "agora"
  var totalMinutes = Math.floor(remainingMs / 60000)
  var totalHours = Math.floor(totalMinutes / 60)
  var days = Math.floor(totalHours / 24)
  var hours = totalHours % 24
  var minutes = totalMinutes % 60
  if (days > 0) return days + "d " + hours + "h"
  if (totalHours > 0) return totalHours + "h " + minutes + "m"
  return Math.max(1, minutes) + "m"
}

function formatDailyCountdown(remainingMs) {
  if (!isFinite(remainingMs) || remainingMs <= 0) return "agora"
  var totalMinutes = Math.floor(remainingMs / 60000)
  var totalHours = Math.floor(totalMinutes / 60)
  var minutes = totalMinutes % 60
  if (totalHours > 0) return totalHours + "h " + minutes + "m"
  return Math.max(1, minutes) + "m"
}

function accountCheckStatus(record, threshold, nowMs) {
  var limit = normalizeCheckThreshold(threshold)
  var now = Number(nowMs)
  if (!isFinite(now)) now = Date.now()
  if (!record || typeof record !== "object") {
    return {
      checked: false,
      combined: 0,
      threshold: limit,
      sessionResetReached: false,
      countdownText: "",
      targetReset: null,
      targetKind: "weekly"
    }
  }

  var sessionAvail = sessionAvailable(record)
  var weeklyAvail = weeklyAvailable(record)
  var combined = sessionAvail + weeklyAvail
  var sessionResetMs = parseResetMs(record.session_reset)
  var weeklyResetMs = parseResetMs(record.weekly_reset)
  var sessionResetReached = record.resetLocal === true
    || !record.session_reset
    || !isFinite(sessionResetMs)
    || now >= sessionResetMs
  var meetsThreshold = combined > limit
  var checked = meetsThreshold && sessionResetReached

  if (checked) {
    return {
      checked: true,
      combined: combined,
      threshold: limit,
      sessionResetReached: sessionResetReached,
      countdownText: "",
      targetReset: null,
      targetKind: ""
    }
  }

  var targetKind = "weekly"
  var targetReset = record.weekly_reset || null
  var targetMs = weeklyResetMs
  if (meetsThreshold && !sessionResetReached) {
    targetKind = "session"
    targetReset = record.session_reset || null
    targetMs = sessionResetMs
  } else if ((!record.weekly_reset || !isFinite(targetMs)) && record.session_reset && isFinite(sessionResetMs)) {
    targetKind = "session"
    targetReset = record.session_reset
    targetMs = sessionResetMs
  }

  var countdownText = isFinite(targetMs) ? formatCountdown(targetMs - now) : ""
  return {
    checked: false,
    combined: combined,
    threshold: limit,
    sessionResetReached: sessionResetReached,
    countdownText: countdownText,
    targetReset: targetReset,
    targetKind: targetKind
  }
}

function dailyResetCountdown(record, nowMs) {
  var now = Number(nowMs)
  if (!isFinite(now)) now = Date.now()
  if (!record || typeof record !== "object" || record.resetLocal === true) {
    return { visible: false, text: "", resetAt: null }
  }
  var sessionResetMs = parseResetMs(record.session_reset)
  if (!isFinite(sessionResetMs) || sessionResetMs <= now) {
    return { visible: false, text: "", resetAt: null }
  }
  return {
    visible: true,
    text: formatDailyCountdown(sessionResetMs - now),
    resetAt: record.session_reset || null
  }
}

function weeklyResetCountdown(record, nowMs) {
  var now = Number(nowMs)
  if (!isFinite(now)) now = Date.now()
  if (!record || typeof record !== "object" || record.resetLocal === true) {
    return { visible: false, text: "", resetAt: null }
  }
  var weeklyResetMs = parseResetMs(record.weekly_reset)
  if (!isFinite(weeklyResetMs)) {
    return { visible: false, text: "", resetAt: null }
  }
  return {
    visible: true,
    text: formatCountdown(weeklyResetMs - now),
    resetAt: record.weekly_reset || null
  }
}

function clampPercent(value) {
  var num = Number(value)
  if (!isFinite(num)) return 0
  return Math.max(0, Math.min(100, Math.round(num)))
}

function severityForPercent(usedPct) {
  var pct = clampPercent(usedPct)
  if (pct >= 90) return "critical"
  if (pct >= 75) return "high"
  if (pct >= 50) return "mid"
  return "low"
}

function emptyState() {
  return {
    version: 1,
    activeId: "",
    activeLinkBackup: null,
    rejectedAutoLinks: {},
    accounts: {}
  }
}

function normalizeResetValue(value) {
  if (!value || typeof value !== "string") return null
  var text = value.trim()
  if (text === "") return null
  var ms = Date.parse(text)
  return isFinite(ms) && ms > 0 ? text : null
}

function isPlaceholderAccountId(id) {
  var text = String(id || "").trim().toLowerCase()
  return text === "" || text === "acct:unknown" || text === "unknown"
}

function cloneRecord(v, fallbackId) {
  if (!v || typeof v !== "object") return null
  var canonicalId = typeof v.id === "string" && v.id !== "" ? v.id : String(fallbackId || "")
  return {
    id: canonicalId,
    aliases: normalizeAliases(v.aliases, canonicalId),
    label: typeof v.label === "string" ? v.label : "",
    plan: typeof v.plan === "string" ? v.plan : "Antigravity",
    accountType: typeof v.accountType === "string" ? v.accountType : "",
    source: typeof v.source === "string" ? v.source : "",
    session_pct: clampPercent(v.session_pct),
    session_reset: normalizeResetValue(v.session_reset),
    weekly_pct: clampPercent(v.weekly_pct),
    weekly_reset: normalizeResetValue(v.weekly_reset),
    tp_session_pct: clampPercent(v.tp_session_pct),
    tp_session_reset: normalizeResetValue(v.tp_session_reset),
    tp_weekly_pct: clampPercent(v.tp_weekly_pct),
    tp_weekly_reset: normalizeResetValue(v.tp_weekly_reset),
    resetLocal: v.resetLocal === true,
    updatedAt: typeof v.updatedAt === "string" ? v.updatedAt : ""
  }
}

function normalizeBackup(raw) {
  if (!raw || typeof raw !== "object") return null
  var cacheId = typeof raw.cacheId === "string" ? raw.cacheId.trim() : ""
  var accountId = typeof raw.accountId === "string" ? raw.accountId.trim() : ""
  if (cacheId === "" || accountId === "") return null
  var prev = raw.previousRecord && typeof raw.previousRecord === "object"
    ? cloneRecord(raw.previousRecord, accountId)
    : null
  return {
    cacheId: cacheId,
    accountId: accountId,
    wasCreated: raw.wasCreated === true,
    addedAlias: raw.addedAlias === true,
    previousRecord: prev
  }
}

function cloneRejectedAutoLinks(raw) {
  var out = {}
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return out
  var keys = Object.keys(raw)
  for (var i = 0; i < keys.length && Object.keys(out).length < MAX_REJECTED_AUTO_LINKS; i++) {
    var cacheKey = String(keys[i] || "").trim()
    var list = raw[keys[i]]
    if (cacheKey === "" || !Array.isArray(list)) continue
    var cleaned = []
    var seen = {}
    for (var j = 0; j < list.length && cleaned.length < MAX_ALIASES; j++) {
      var acctId = typeof list[j] === "string" ? list[j].trim() : ""
      if (acctId === "" || seen[acctId]) continue
      seen[acctId] = true
      cleaned.push(acctId)
    }
    if (cleaned.length > 0) out[cacheKey] = cleaned
  }
  return out
}

function parseState(rawText) {
  var base = emptyState()
  if (!rawText || typeof rawText !== "string") return base
  try {
    var parsed = JSON.parse(rawText)
    if (!parsed || typeof parsed !== "object") return base
    if (typeof parsed.activeId === "string") base.activeId = parsed.activeId
    base.activeLinkBackup = normalizeBackup(parsed.activeLinkBackup)
    base.rejectedAutoLinks = cloneRejectedAutoLinks(parsed.rejectedAutoLinks)
    if (parsed.accounts && typeof parsed.accounts === "object" && !Array.isArray(parsed.accounts)) {
      base.accounts = parsed.accounts
    }
    return base
  } catch (e) {
    return base
  }
}

function serializeState(state) {
  return JSON.stringify(state || emptyState(), null, 2) + "\n"
}

function shortAccountId(id) {
  var text = String(id || "").trim()
  if (text.indexOf("unlinked:") === 0) text = text.slice(9)
  if (text.indexOf("acct:") === 0) text = text.slice(5)
  if (text.length > 8) return text.slice(0, 8)
  return text || "conta"
}

function displayLabel(record) {
  if (!record) return "conta"
  var label = typeof record.label === "string" ? record.label.trim() : ""
  if (label !== "") return label
  return shortAccountId(record.id)
}

function shortTabLabel(record) {
  if (!record) return "conta"
  var label = typeof record.label === "string" ? record.label.trim() : ""
  if (label !== "") {
    var at = label.indexOf("@")
    if (at > 0 && label.length > 14) return label.slice(0, at)
    return label.length > 14 ? label.slice(0, 14) : label
  }
  return shortAccountId(record.id)
}

function weeklyAvailable(record) {
  if (!record) return 0
  return clampPercent(100 - clampPercent(record.weekly_pct))
}

function sessionAvailable(record) {
  if (!record) return 0
  return clampPercent(100 - clampPercent(record.session_pct))
}

function accountTypeLabel(key) {
  if (key === "pro") return "Pro"
  if (key === "ultra") return "Ultra"
  if (key === "jio") return "Jio"
  if (key === "plus") return "Plus"
  if (key === "team") return "Team"
  if (key === "enterprise") return "Enterprise"
  return "Free"
}

function normalizeAccountType(raw) {
  var text = String(raw || "").trim()
  if (text === "") return { key: "", label: "" }
  var lower = text.toLowerCase()
  if (lower === "antigravity") return { key: "", label: "" }
  if (lower.indexOf("ultra") !== -1) return { key: "ultra", label: "Ultra" }
  if (lower.indexOf("jio") !== -1) return { key: "jio", label: "Jio" }
  if (lower.indexOf("pro") !== -1) return { key: "pro", label: "Pro" }
  if (lower.indexOf("enterprise") !== -1) return { key: "enterprise", label: "Enterprise" }
  if (lower.indexOf("team") !== -1) return { key: "team", label: "Team" }
  if (lower.indexOf("plus") !== -1) return { key: "plus", label: "Plus" }
  if (lower.indexOf("free") !== -1 || lower.indexOf("grát") !== -1 || lower.indexOf("gratis") !== -1) {
    return { key: "free", label: "Free" }
  }
  var shortLabel = text.length > 12 ? text.slice(0, 12) : text
  return { key: "custom", label: shortLabel }
}

function accountTypeInfo(record) {
  if (!record) return { key: "free", label: "Free", isPaid: false }
  var explicit = normalizeAccountType(record.accountType)
  if (explicit.key !== "") {
    return {
      key: explicit.key,
      label: explicit.label,
      isPaid: explicit.key !== "free"
    }
  }
  var fromPlan = normalizeAccountType(record.plan)
  if (fromPlan.key !== "") {
    return {
      key: fromPlan.key,
      label: fromPlan.label,
      isPaid: fromPlan.key !== "free"
    }
  }
  return { key: "free", label: "Free", isPaid: false }
}

function nextAccountType(record) {
  var current = accountTypeInfo(record).key
  if (current === "free") return "pro"
  if (current === "pro") return "ultra"
  if (current === "ultra") return "jio"
  return "free"
}

function normalizeAliases(rawAliases, canonicalId) {
  var out = []
  var seen = {}
  var primary = String(canonicalId || "").trim()
  if (primary !== "") seen[primary] = true
  if (!Array.isArray(rawAliases)) return out
  for (var i = 0; i < rawAliases.length && out.length < MAX_ALIASES; i++) {
    if (typeof rawAliases[i] !== "string") continue
    var alias = rawAliases[i].trim()
    if (isPlaceholderAccountId(alias) || seen[alias]) continue
    seen[alias] = true
    out.push(alias)
  }
  return out
}

function findAccountIdByAlias(accounts, rawId) {
  var id = String(rawId || "").trim()
  if (isPlaceholderAccountId(id) || !accounts || typeof accounts !== "object") return ""
  if (accounts[id]) return id
  var keys = Object.keys(accounts)
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i]
    var rec = accounts[k]
    if (!rec || typeof rec !== "object") continue
    if (rec.id === id) return k
    if (Array.isArray(rec.aliases) && rec.aliases.indexOf(id) !== -1) return k
  }
  return ""
}

function findUniqueAccountIdByWeeklyReset(accounts, cache, rejectedAccountIds) {
  if (!accounts || typeof accounts !== "object" || !cache || typeof cache !== "object") return ""
  if (typeof cache.source === "string" && cache.source.trim().toLowerCase() === "remote") return ""
  var cacheWeeklyPct = clampPercent(cache.weekly_pct)
  if (cacheWeeklyPct <= 0) return ""
  var cacheResetMs = parseResetMs(cache.weekly_reset)
  if (!isFinite(cacheResetMs)) return ""
  var rejected = Array.isArray(rejectedAccountIds) ? rejectedAccountIds : []
  var keys = Object.keys(accounts)
  var matches = []
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i]
    if (rejected.indexOf(k) !== -1) continue
    var rec = accounts[k]
    if (!rec || typeof rec !== "object") continue
    if (rec.resetLocal === true) continue
    if (clampPercent(rec.weekly_pct) <= 0) continue
    if (parseResetMs(rec.weekly_reset) === cacheResetMs) matches.push(k)
  }
  return matches.length === 1 ? matches[0] : ""
}

function cloneAccounts(map) {
  var out = {}
  if (!map || typeof map !== "object") return out
  var keys = Object.keys(map)
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i]
    var cloned = cloneRecord(map[k], k)
    if (cloned) out[k] = cloned
  }
  return out
}

function hasNumericMetric(value) {
  if (value === null || value === undefined || value === "") return false
  return isFinite(Number(value))
}

function parseCacheSnapshot(cacheRawText) {
  if (!cacheRawText || typeof cacheRawText !== "string") {
    return { valid: false, cacheId: "", snapshot: null }
  }
  var cache = null
  try {
    cache = JSON.parse(cacheRawText)
  } catch (e) {
    return { valid: false, cacheId: "", snapshot: null }
  }
  if (!cache || typeof cache !== "object") {
    return { valid: false, cacheId: "", snapshot: null }
  }
  var hasMetrics = hasNumericMetric(cache.session_pct)
    || hasNumericMetric(cache.weekly_pct)
    || hasNumericMetric(cache.tp_session_pct)
    || hasNumericMetric(cache.tp_weekly_pct)
  if (!hasMetrics) {
    return { valid: false, cacheId: "", snapshot: null }
  }
  var rawAccount = typeof cache.account === "string" ? cache.account.trim() : ""
  var cacheId = isPlaceholderAccountId(rawAccount) ? "" : rawAccount
  return { valid: true, cacheId: cacheId, snapshot: cache }
}

function applySnapshotToRecord(prev, canonicalId, cacheId, cache, nowIso) {
  var baseId = prev && prev.id ? prev.id : canonicalId
  var prevAliases = prev ? normalizeAliases(prev.aliases, baseId) : []
  var nextAliases = (!isPlaceholderAccountId(cacheId) && cacheId !== baseId)
    ? normalizeAliases(prevAliases.concat([cacheId]), baseId)
    : prevAliases
  var hasSession = hasNumericMetric(cache.session_pct)
  var hasWeekly = hasNumericMetric(cache.weekly_pct)
  var hasTpSession = hasNumericMetric(cache.tp_session_pct)
  var hasTpWeekly = hasNumericMetric(cache.tp_weekly_pct)
  var nextSource = typeof cache.source === "string" && cache.source.trim() !== ""
    ? cache.source.trim()
    : (prev && typeof prev.source === "string" ? prev.source : "")
  return {
    id: baseId,
    aliases: nextAliases,
    label: prev ? prev.label : "",
    plan: typeof cache.plan === "string" && cache.plan !== "" ? cache.plan : (prev ? prev.plan : "Antigravity"),
    accountType: prev && typeof prev.accountType === "string" ? prev.accountType : "",
    source: nextSource,
    session_pct: hasSession ? clampPercent(cache.session_pct) : (prev ? clampPercent(prev.session_pct) : 0),
    session_reset: hasSession ? normalizeResetValue(cache.session_reset) : (prev ? normalizeResetValue(prev.session_reset) : null),
    weekly_pct: hasWeekly ? clampPercent(cache.weekly_pct) : (prev ? clampPercent(prev.weekly_pct) : 0),
    weekly_reset: hasWeekly ? normalizeResetValue(cache.weekly_reset) : (prev ? normalizeResetValue(prev.weekly_reset) : null),
    tp_session_pct: hasTpSession ? clampPercent(cache.tp_session_pct) : (prev ? clampPercent(prev.tp_session_pct) : 0),
    tp_session_reset: hasTpSession ? normalizeResetValue(cache.tp_session_reset) : (prev ? normalizeResetValue(prev.tp_session_reset) : null),
    tp_weekly_pct: hasTpWeekly ? clampPercent(cache.tp_weekly_pct) : (prev ? clampPercent(prev.tp_weekly_pct) : 0),
    tp_weekly_reset: hasTpWeekly ? normalizeResetValue(cache.tp_weekly_reset) : (prev ? normalizeResetValue(prev.tp_weekly_reset) : null),
    resetLocal: false,
    updatedAt: typeof nowIso === "string" ? nowIso : (prev ? prev.updatedAt : "")
  }
}

function uniqueUnlinkedKey(accounts, baseId) {
  var candidate = "unlinked:" + String(baseId || "acct").replace(/^unlinked:/, "")
  if (!accounts[candidate]) return candidate
  var n = 2
  while (accounts[candidate + "-" + n]) n++
  return candidate + "-" + n
}

function rollbackBackup(accounts, rawBackup, cacheId, targetId) {
  var backup = normalizeBackup(rawBackup)
  var survivingKey = ""
  if (backup && (cacheId === "" || backup.cacheId === cacheId) && backup.accountId !== targetId && accounts[backup.accountId]) {
    if (backup.wasCreated) {
      delete accounts[backup.accountId]
    } else if (backup.previousRecord) {
      accounts[backup.accountId] = cloneRecord(backup.previousRecord, backup.accountId)
      survivingKey = backup.accountId
    }
  }
  if (cacheId !== "") {
    var keys = Object.keys(accounts)
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i]
      if (k === targetId) continue
      var rec = accounts[k]
      if (!rec || typeof rec !== "object") continue
      if (Array.isArray(rec.aliases) && rec.aliases.indexOf(cacheId) !== -1) {
        rec.aliases = rec.aliases.filter(function(a) { return a !== cacheId })
      }
      if (rec.id === cacheId || k === cacheId) {
        var newId = rec.aliases.length > 0 ? rec.aliases.shift() : uniqueUnlinkedKey(accounts, cacheId)
        rec.id = newId
        rec.aliases = normalizeAliases(rec.aliases, newId)
        delete accounts[k]
        accounts[newId] = rec
        if (backup && k === backup.accountId) survivingKey = newId
      }
    }
  }
  return survivingKey
}

function addRejectedAutoLink(rejectedMap, cacheId, accountId) {
  var out = cloneRejectedAutoLinks(rejectedMap)
  if (!cacheId || !accountId) return out
  var list = Array.isArray(out[cacheId]) ? out[cacheId].slice() : []
  if (list.indexOf(accountId) === -1 && list.length < MAX_ALIASES) {
    list.push(accountId)
  }
  out[cacheId] = list
  return out
}

function removeRejectedAutoLink(rejectedMap, cacheId, accountId) {
  var out = cloneRejectedAutoLinks(rejectedMap)
  if (!cacheId || !out[cacheId]) return out
  if (!accountId) {
    delete out[cacheId]
    return out
  }
  var filtered = out[cacheId].filter(function(id) { return id !== accountId })
  if (filtered.length > 0) out[cacheId] = filtered
  else delete out[cacheId]
  return out
}

function mergeActiveSnapshot(state, cacheRawText, nowIso) {
  var current = state && typeof state === "object" ? state : emptyState()
  var parsed = parseCacheSnapshot(cacheRawText)
  if (!parsed.valid) {
    return {
      state: current,
      changed: false,
      identified: (current.activeId || "") !== "",
      cacheId: "",
      snapshot: null
    }
  }
  var cacheId = parsed.cacheId
  var cache = parsed.snapshot
  var accounts = cloneAccounts(current.accounts)
  var rejectedMap = cloneRejectedAutoLinks(current.rejectedAutoLinks)
  var matchedId = ""
  var matchedByReset = false

  if (cacheId !== "") {
    matchedId = findAccountIdByAlias(accounts, cacheId)
    if (matchedId === "") {
      matchedId = findUniqueAccountIdByWeeklyReset(accounts, cache, rejectedMap[cacheId] || [])
      matchedByReset = matchedId !== ""
    }
  }

  if (matchedId === "") {
    var prevBackup = normalizeBackup(current.activeLinkBackup)
    var changedUnidentified = (current.activeId || "") !== "" || prevBackup !== null
    return {
      state: {
        version: 1,
        activeId: "",
        activeLinkBackup: null,
        rejectedAutoLinks: rejectedMap,
        accounts: accounts
      },
      changed: changedUnidentified,
      identified: false,
      cacheId: cacheId,
      snapshot: cache
    }
  }

  var prev = accounts[matchedId]
  var existingBackup = normalizeBackup(current.activeLinkBackup)
  var nextBackup = null
  if (existingBackup && existingBackup.cacheId === cacheId && existingBackup.accountId === matchedId) {
    nextBackup = existingBackup
  } else if (prev && (matchedByReset || (current.activeId || "") !== matchedId)) {
    nextBackup = {
      cacheId: cacheId,
      accountId: matchedId,
      wasCreated: false,
      addedAlias: matchedByReset,
      previousRecord: cloneRecord(prev, matchedId)
    }
  }

  var incomingSource = typeof cache.source === "string" ? cache.source.trim().toLowerCase() : ""
  var prevSource = prev && typeof prev.source === "string" ? prev.source.trim().toLowerCase() : ""
  var preserveLocalFromRemote = prev && incomingSource === "remote" && (prevSource === "agy" || prevSource === "local")
  var next = preserveLocalFromRemote
    ? cloneRecord(prev, matchedId)
    : applySnapshotToRecord(prev, matchedId, cacheId, cache, nowIso)
  if (preserveLocalFromRemote && !isPlaceholderAccountId(cacheId) && cacheId !== next.id) {
    next.aliases = normalizeAliases(next.aliases.concat([cacheId]), next.id)
  }
  var changed = current.activeId !== matchedId
    || !prev
    || matchedByReset
    || prev.aliases.length !== next.aliases.length
    || prev.source !== next.source
    || prev.session_pct !== next.session_pct
    || prev.session_reset !== next.session_reset
    || prev.weekly_pct !== next.weekly_pct
    || prev.weekly_reset !== next.weekly_reset
    || prev.tp_session_pct !== next.tp_session_pct
    || prev.tp_session_reset !== next.tp_session_reset
    || prev.tp_weekly_pct !== next.tp_weekly_pct
    || prev.tp_weekly_reset !== next.tp_weekly_reset
    || prev.resetLocal !== false
    || JSON.stringify(existingBackup) !== JSON.stringify(nextBackup)

  accounts[matchedId] = next
  return {
    state: {
      version: 1,
      activeId: matchedId,
      activeLinkBackup: nextBackup,
      rejectedAutoLinks: rejectedMap,
      accounts: accounts
    },
    changed: changed,
    identified: true,
    activeId: matchedId,
    cacheId: cacheId,
    snapshot: cache
  }
}

function addNewAccountFromSnapshot(state, cacheRawText, nowIso, customLabel) {
  var current = state && typeof state === "object" ? state : emptyState()
  var parsed = parseCacheSnapshot(cacheRawText)
  if (!parsed.valid) return { state: current, changed: false, activeId: "" }

  var cacheId = parsed.cacheId
  var cache = parsed.snapshot
  var accounts = cloneAccounts(current.accounts)
  var rejectedMap = removeRejectedAutoLink(current.rejectedAutoLinks, cacheId, "")
  if (cacheId !== "") {
    rollbackBackup(accounts, current.activeLinkBackup, cacheId, "")
  }

  var newId = (cacheId !== "" && !accounts[cacheId]) ? cacheId : ("manual:" + Date.now())
  while (accounts[newId]) newId = newId + "-new"

  var record = applySnapshotToRecord(null, newId, "", cache, nowIso)
  record.label = String(customLabel || "").trim().slice(0, 120)
  accounts[newId] = record

  var backup = {
    cacheId: cacheId !== "" ? cacheId : newId,
    accountId: newId,
    wasCreated: true,
    addedAlias: false,
    previousRecord: null
  }

  return {
    state: {
      version: 1,
      activeId: newId,
      activeLinkBackup: backup,
      rejectedAutoLinks: rejectedMap,
      accounts: accounts
    },
    changed: true,
    activeId: newId
  }
}

function linkCurrentSnapshotToAccount(state, targetAccountId, cacheRawText, nowIso) {
  var current = state && typeof state === "object" ? state : emptyState()
  var parsed = parseCacheSnapshot(cacheRawText)
  if (!parsed.valid) return { state: current, changed: false, activeId: "" }

  var cacheId = parsed.cacheId
  var cache = parsed.snapshot
  var accounts = cloneAccounts(current.accounts)
  var targetId = findAccountIdByAlias(accounts, targetAccountId)
  if (targetId === "" || !accounts[targetId]) return { state: current, changed: false, activeId: "" }

  if (current.activeId === targetId && (cacheId === "" || findAccountIdByAlias(accounts, cacheId) === targetId)) {
    return { state: current, changed: false, activeId: targetId }
  }

  rollbackBackup(accounts, current.activeLinkBackup, cacheId, targetId)
  if (!accounts[targetId]) return { state: current, changed: false, activeId: "" }

  var targetBefore = cloneRecord(accounts[targetId], targetId)
  var addedAlias = cacheId !== "" && targetBefore.id !== cacheId && targetBefore.aliases.indexOf(cacheId) === -1
  var backup = {
    cacheId: cacheId !== "" ? cacheId : targetId,
    accountId: targetId,
    wasCreated: false,
    addedAlias: addedAlias,
    previousRecord: targetBefore
  }

  accounts[targetId] = applySnapshotToRecord(targetBefore, targetId, cacheId, cache, nowIso)
  var rejectedMap = removeRejectedAutoLink(current.rejectedAutoLinks, cacheId, targetId)

  return {
    state: {
      version: 1,
      activeId: targetId,
      activeLinkBackup: backup,
      rejectedAutoLinks: rejectedMap,
      accounts: accounts
    },
    changed: true,
    activeId: targetId
  }
}

function unlinkCurrentSnapshot(state, cacheRawText) {
  var current = state && typeof state === "object" ? state : emptyState()
  var prevId = typeof current.activeId === "string" ? current.activeId : ""
  if (prevId === "") return { state: current, changed: false }

  var parsed = parseCacheSnapshot(cacheRawText)
  var existingBackup = normalizeBackup(current.activeLinkBackup)
  var cacheId = parsed.valid && parsed.cacheId !== ""
    ? parsed.cacheId
    : (existingBackup ? existingBackup.cacheId : "")
  var accounts = cloneAccounts(current.accounts)
  var wasCreated = !!(existingBackup && existingBackup.accountId === prevId && existingBackup.wasCreated)
  var survivingKey = rollbackBackup(accounts, existingBackup, cacheId, "")
  var rejectedMap = cloneRejectedAutoLinks(current.rejectedAutoLinks)
  if (!wasCreated && cacheId !== "") {
    var rejectTarget = survivingKey !== "" ? survivingKey : (accounts[prevId] ? prevId : "")
    if (rejectTarget !== "") rejectedMap = addRejectedAutoLink(rejectedMap, cacheId, rejectTarget)
  }

  return {
    state: {
      version: 1,
      activeId: "",
      activeLinkBackup: null,
      rejectedAutoLinks: rejectedMap,
      accounts: accounts
    },
    changed: true
  }
}

function renameAccount(state, accountId, newLabel) {
  var current = state && typeof state === "object" ? state : emptyState()
  var accounts = cloneAccounts(current.accounts)
  var id = findAccountIdByAlias(accounts, accountId)
  if (id === "" || !accounts[id]) return { state: current, changed: false }
  var cleaned = String(newLabel || "").trim().slice(0, 120)
  if (accounts[id].label === cleaned) return { state: current, changed: false }
  // Preserva estritamente o ID e aliases; apenas o rótulo exibido é alterado.
  accounts[id].label = cleaned
  return {
    state: {
      version: 1,
      activeId: current.activeId || "",
      activeLinkBackup: normalizeBackup(current.activeLinkBackup),
      rejectedAutoLinks: cloneRejectedAutoLinks(current.rejectedAutoLinks),
      accounts: accounts
    },
    changed: true
  }
}

function deleteAccount(state, accountId) {
  var current = state && typeof state === "object" ? state : emptyState()
  var accounts = cloneAccounts(current.accounts)
  var id = findAccountIdByAlias(accounts, accountId)
  if (id === "" || !accounts[id]) return { state: current, changed: false }
  delete accounts[id]
  var nextActiveId = current.activeId === id ? "" : (current.activeId || "")
  var backup = normalizeBackup(current.activeLinkBackup)
  if (backup && backup.accountId === id) backup = null
  return {
    state: {
      version: 1,
      activeId: nextActiveId,
      activeLinkBackup: backup,
      rejectedAutoLinks: cloneRejectedAutoLinks(current.rejectedAutoLinks),
      accounts: accounts
    },
    changed: true
  }
}

function setAccountType(state, accountId, newType) {
  var current = state && typeof state === "object" ? state : emptyState()
  var accounts = cloneAccounts(current.accounts)
  var id = findAccountIdByAlias(accounts, accountId)
  if (id === "" || !accounts[id]) return { state: current, changed: false }
  var normalized = normalizeAccountType(newType)
  var cleaned = normalized.key !== "" ? (normalized.key === "custom" ? normalized.label : normalized.key) : ""
  if (accounts[id].accountType === cleaned) return { state: current, changed: false }
  accounts[id].accountType = cleaned
  return {
    state: {
      version: 1,
      activeId: current.activeId || "",
      activeLinkBackup: normalizeBackup(current.activeLinkBackup),
      rejectedAutoLinks: cloneRejectedAutoLinks(current.rejectedAutoLinks),
      accounts: accounts
    },
    changed: true
  }
}

function resetAccountLimits(state, accountId, nowIso) {
  var current = state && typeof state === "object" ? state : emptyState()
  var accounts = cloneAccounts(current.accounts)
  var id = findAccountIdByAlias(accounts, accountId)
  if (id === "" || id === current.activeId || !accounts[id]) return { state: current, changed: false }
  accounts[id].session_pct = 0
  accounts[id].session_reset = null
  accounts[id].weekly_pct = 0
  accounts[id].weekly_reset = null
  accounts[id].tp_session_pct = 0
  accounts[id].tp_session_reset = null
  accounts[id].tp_weekly_pct = 0
  accounts[id].tp_weekly_reset = null
  accounts[id].resetLocal = true
  accounts[id].updatedAt = typeof nowIso === "string" ? nowIso : accounts[id].updatedAt
  return {
    state: {
      version: 1,
      activeId: current.activeId || "",
      activeLinkBackup: normalizeBackup(current.activeLinkBackup),
      rejectedAutoLinks: cloneRejectedAutoLinks(current.rejectedAutoLinks),
      accounts: accounts
    },
    changed: true
  }
}

function parseResetMs(value) {
  if (!value || typeof value !== "string") return Number.POSITIVE_INFINITY
  var ms = Date.parse(value)
  return isFinite(ms) && ms > 0 ? ms : Number.POSITIVE_INFINITY
}

function resetTimesEqual(a, b) {
  var ma = parseResetMs(a)
  var mb = parseResetMs(b)
  if (!isFinite(ma) && !isFinite(mb)) return true
  if (!isFinite(ma) || !isFinite(mb)) return false
  return ma === mb
}

function extractEntryMetrics(sections) {
  var out = {
    hasSession: false,
    session_pct: 0,
    session_reset: null,
    hasWeekly: false,
    weekly_pct: 0,
    weekly_reset: null,
    hasTpSession: false,
    tp_session_pct: 0,
    tp_session_reset: null,
    hasTpWeekly: false,
    tp_weekly_pct: 0,
    tp_weekly_reset: null
  }
  if (!Array.isArray(sections)) return out
  var heading = ""
  for (var i = 0; i < sections.length; i++) {
    var row = sections[i]
    if (!row || typeof row !== "object") continue
    if (row.type === "text" && (!row.value || String(row.value).trim() === "")) {
      heading = String(row.label || "").trim().toLowerCase()
      continue
    }
    if (row.type !== "metric") continue
    var label = String(row.label || "").trim()
    var secs = Math.floor(Number(row.window_secs))
    var isWeekly = secs === WEEKLY_WINDOW_SECS || heading === "weekly"
    var isSession = secs === SESSION_WINDOW_SECS || heading === "session"
    if (label === "Gemini") {
      if (isSession && !out.hasSession) {
        out.hasSession = true
        out.session_pct = clampPercent(row.percent)
        out.session_reset = normalizeResetValue(row.reset_at)
      } else if (isWeekly && !out.hasWeekly) {
        out.hasWeekly = true
        out.weekly_pct = clampPercent(row.percent)
        out.weekly_reset = normalizeResetValue(row.reset_at)
      }
    } else if (label === "Third-party models" || label === "Claude & GPT OSS") {
      if (isSession && !out.hasTpSession) {
        out.hasTpSession = true
        out.tp_session_pct = clampPercent(row.percent)
        out.tp_session_reset = normalizeResetValue(row.reset_at)
      } else if (isWeekly && !out.hasTpWeekly) {
        out.hasTpWeekly = true
        out.tp_weekly_pct = clampPercent(row.percent)
        out.tp_weekly_reset = normalizeResetValue(row.reset_at)
      }
    }
  }
  return out
}

function sectionsMatchRecord(sections, record) {
  if (!record || typeof record !== "object") return false
  var extracted = extractEntryMetrics(sections)
  if (!extracted.hasSession && !extracted.hasWeekly && !extracted.hasTpSession && !extracted.hasTpWeekly) {
    return false
  }
  if (extracted.hasSession) {
    if (extracted.session_pct !== clampPercent(record.session_pct)) return false
    if (!resetTimesEqual(extracted.session_reset, record.session_reset)) return false
  }
  if (extracted.hasWeekly) {
    if (extracted.weekly_pct !== clampPercent(record.weekly_pct)) return false
    if (!resetTimesEqual(extracted.weekly_reset, record.weekly_reset)) return false
  }
  if (extracted.hasTpSession) {
    if (extracted.tp_session_pct !== clampPercent(record.tp_session_pct)) return false
    if (!resetTimesEqual(extracted.tp_session_reset, record.tp_session_reset)) return false
  }
  if (extracted.hasTpWeekly) {
    if (extracted.tp_weekly_pct !== clampPercent(record.tp_weekly_pct)) return false
    if (!resetTimesEqual(extracted.tp_weekly_reset, record.tp_weekly_reset)) return false
  }
  return true
}

function orderedAccounts(state, threshold, nowMs) {
  var current = state && typeof state === "object" ? state : emptyState()
  var activeId = typeof current.activeId === "string" ? current.activeId : ""
  var limit = normalizeCheckThreshold(threshold)
  var now = Number(nowMs)
  if (!isFinite(now)) now = Date.now()
  var map = current.accounts && typeof current.accounts === "object" ? current.accounts : {}
  var keys = Object.keys(map)
  var active = null
  var others = []

  for (var i = 0; i < keys.length; i++) {
    var id = keys[i]
    var rec = map[id]
    if (!rec || typeof rec !== "object") continue
    var item = {
      id: typeof rec.id === "string" && rec.id !== "" ? rec.id : id,
      aliases: normalizeAliases(rec.aliases, typeof rec.id === "string" && rec.id !== "" ? rec.id : id),
      label: typeof rec.label === "string" ? rec.label : "",
      plan: typeof rec.plan === "string" ? rec.plan : "Antigravity",
      accountType: typeof rec.accountType === "string" ? rec.accountType : "",
      accountTypeInfo: accountTypeInfo(rec),
      session_pct: clampPercent(rec.session_pct),
      session_reset: rec.session_reset || null,
      weekly_pct: clampPercent(rec.weekly_pct),
      weekly_reset: rec.weekly_reset || null,
      tp_session_pct: clampPercent(rec.tp_session_pct),
      tp_session_reset: rec.tp_session_reset || null,
      tp_weekly_pct: clampPercent(rec.tp_weekly_pct),
      tp_weekly_reset: rec.tp_weekly_reset || null,
      resetLocal: rec.resetLocal === true,
      updatedAt: typeof rec.updatedAt === "string" ? rec.updatedAt : "",
      isActive: id === activeId,
      weeklyAvailable: weeklyAvailable(rec),
      sessionAvailable: sessionAvailable(rec),
      combinedAvailable: weeklyAvailable(rec) + sessionAvailable(rec),
      resetMs: parseResetMs(rec.weekly_reset),
      sessionResetMs: parseResetMs(rec.session_reset)
    }
    if (item.isActive) active = item
    else others.push(item)
  }

  // Encontra o reset diário futuro mais próximo entre as contas inativas.
  var earliestFutureDailyMs = Number.POSITIVE_INFINITY
  for (var d = 0; d < others.length; d++) {
    var sMs = others[d].sessionResetMs
    if (isFinite(sMs) && sMs > now && sMs < earliestFutureDailyMs) {
      earliestFutureDailyMs = sMs
    }
  }

  function tierFor(item) {
    // 1. Reset semanal mais próximo que qualquer reset diário futuro (ou já vencido).
    if (isFinite(item.resetMs)
      && (item.resetMs <= now || (isFinite(earliestFutureDailyMs) && item.resetMs < earliestFutureDailyMs))) {
      return 1
    }
    // 2. Soma após o reset diário (100% diário + semanal) maior que o percentual definido nas configurações.
    if ((100 + item.weeklyAvailable) > limit) {
      return 2
    }
    // 3. Demais contas ordenadas pelo reset semanal mais próximo.
    return 3
  }

  others.sort(function(a, b) {
    var ta = tierFor(a)
    var tb = tierFor(b)
    if (ta !== tb) return ta - tb

    if (ta === 1) {
      if (a.resetMs !== b.resetMs) return a.resetMs < b.resetMs ? -1 : 1
      if (a.combinedAvailable !== b.combinedAvailable) return b.combinedAvailable - a.combinedAvailable
    } else if (ta === 2) {
      if (a.sessionResetMs !== b.sessionResetMs) return a.sessionResetMs < b.sessionResetMs ? -1 : 1
      if (a.combinedAvailable !== b.combinedAvailable) return b.combinedAvailable - a.combinedAvailable
      if (a.resetMs !== b.resetMs) return a.resetMs < b.resetMs ? -1 : 1
    } else {
      if (a.resetMs !== b.resetMs) return a.resetMs < b.resetMs ? -1 : 1
      if (a.combinedAvailable !== b.combinedAvailable) return b.combinedAvailable - a.combinedAvailable
    }

    return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0)
  })

  var result = []
  if (active) result.push(active)
  for (var j = 0; j < others.length; j++) result.push(others[j])
  return result
}

function metricValueText(usedPct, showAs) {
  var used = clampPercent(usedPct)
  if (showAs === "left") return String(clampPercent(100 - used)) + "%"
  return String(used) + "%"
}

function buildSectionsForAccount(record, showAs, antigravityFlags) {
  if (!record) return []
  var showGemini = !antigravityFlags || antigravityFlags.gemini !== false
  var showTp = !antigravityFlags || antigravityFlags.third_party !== false
  var rows = []

  function pushMetric(label, usedPct, resetAt, windowSecs) {
    var used = clampPercent(usedPct)
    rows.push({
      type: "metric",
      label: label,
      value: metricValueText(used, showAs),
      percent: used,
      reset_at: record.resetLocal ? null : (resetAt || null),
      detail: record.resetLocal ? "Resetado localmente" : "",
      severity: severityForPercent(used),
      window_secs: windowSecs,
      headline: "percent"
    })
  }

  if (showGemini || showTp) {
    rows.push({ type: "spacer" })
    rows.push({ type: "text", label: "Session", value: "" })
    if (showGemini) {
      rows.push({ type: "spacer" })
      pushMetric("Gemini", record.session_pct, record.session_reset, SESSION_WINDOW_SECS)
    }
    if (showTp) {
      rows.push({ type: "spacer" })
      pushMetric("Third-party models", record.tp_session_pct, record.tp_session_reset, SESSION_WINDOW_SECS)
    }

    rows.push({ type: "spacer" })
    rows.push({ type: "text", label: "Weekly", value: "" })
    if (showGemini) {
      rows.push({ type: "spacer" })
      pushMetric("Gemini", record.weekly_pct, record.weekly_reset, WEEKLY_WINDOW_SECS)
    }
    if (showTp) {
      rows.push({ type: "spacer" })
      pushMetric("Third-party models", record.tp_weekly_pct, record.tp_weekly_reset, WEEKLY_WINDOW_SECS)
    }
  }
  return rows
}
