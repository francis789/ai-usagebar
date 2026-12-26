import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "I18n.js" as I18n
import "Notice.js" as Notice
import "Priority.js" as Priority
import "AccountsHistory.js" as AccountsHistory

// Native Omarchy Quattro popup. BarWidget.qml owns the bar slot and injects
// its button as this panel's anchor; collection stays in the Rust binary.
Panel {
  id: root
  moduleName: "akitaonrails.ai-usagebar"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property color track: Style.selectedFillFor(foreground, Commons.Color.accent)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property bool vertical: bar ? bar.vertical : false

  // RAG palette from Omarchy colors.toml (same source as Waybar Theme).
  property string hexGreen: "#98c379"
  property string hexYellow: "#e5c07b"
  property string hexOrange: "#d19a66"
  property string hexRed: "#e06c75"
  property color themeGreen: hexGreen
  property color themeYellow: hexYellow
  property color themeOrange: hexOrange
  property color themeRed: hexRed

  property var entries: []
  property string primaryProvider: ""
  property string selectedEntryId: ""
  property string loadError: ""
  property string commandStderr: ""
  property string commandStdout: ""
  property bool loading: true
  property int lastExitCode: 0
  property bool refreshQueued: false
  property double lastSuccessfulMs: 0
  property double lastCacheSyncRefreshMs: 0
  property double nowMs: Date.now()
  property bool cursorActive: false
  property bool settingsOpen: false

  readonly property int recentHours: Priority.normalizeHours(setting("recentHours", 3))
  property bool priorityHistoryAvailable: true
  readonly property bool priorityAlert: Model.booleanSetting(setting("priorityAlert", true), true)
  readonly property int alertUnusedPercent: Priority.normalizeAlertPercent(setting("alertUnusedPercent", 50))
  readonly property int alertHours: Priority.normalizeAlertHours(setting("alertHours", 24))
  // A ranking computed with other parameters is dropped, never shown as current.
  function resetPriorities() {
    ranking = []
    if (lastSuccessfulMs > 0) startRefresh()
  }
  onRecentHoursChanged: resetPriorities()
  onAlertUnusedPercentChanged: resetPriorities()
  onAlertHoursChanged: resetPriorities()
  function setRecentHours(value) {
    var next = Priority.normalizeHours(value)
    if (next !== recentHours) persistWidgetSettings({recentHours: next})
  }
  property var ranking: []
  property bool priorityOpen: false
  readonly property bool showPriorities: Model.booleanSetting(setting("showPriorities", false), false)
  readonly property bool showPriorityShortcut: showPriorities && Model.booleanSetting(setting("showPriorityShortcut", false), false)
  // Quota at risk of being lost at its reset; the bar paints it red even when
  // the optional shortcut is off. Rust owns the urgency rule.
  readonly property var urgentPriority: {
    if (!showPriorities || !priorityAlert) return null
    for (var i = 0; i < ranking.length; i++)
      if (Priority.stateKey(ranking[i]) === "urgent" && !hiddenFromBar(ranking[i].entry_id)) return ranking[i]
    return null
  }
  // The bar follows "show in the bar" (hiddenBarEntries) for priorities too:
  // a provider hidden from the bar neither alerts nor is recommended there.
  // The panel's own list still shows every provider.
  function hiddenFromBar(id) {
    return Array.isArray(hiddenBarEntries) && hiddenBarEntries.indexOf(id) >= 0
  }
  readonly property var barRecommendation: {
    for (var i = 0; i < ranking.length; i++)
      if (ranking[i].status === "priority" && !hiddenFromBar(ranking[i].entry_id)) return ranking[i]
    return null
  }
  onShowPrioritiesChanged: {
    if (!showPriorities) priorityOpen = false
    resetPriorities()
  }
  function openPriorities() {
    if (!showPriorities) return
    settingsOpen = false
    priorityOpen = true
    if (!opened) open()
    if (panelFlick) panelFlick.contentY = 0
  }
  // The bar's priority chip toggles like a provider chip: a second press on the
  // view already showing closes the panel.
  function togglePriorities() {
    if (opened && priorityOpen) close()
    else openPriorities()
  }
  function priorityTr() { return function(key, params) { return root.tr(key, params) } }
  function priorityRow(row) {
    return Object.assign({}, row, {window: I18n.displayLabel(uiLocale, row.window)})
  }
  function priorityFacts(row) {
    return Priority.facts(priorityRow(row), nowMs, priorityHistoryAvailable, priorityTr())
  }
  // An unavailable card names the provider's own reason after the conclusion.
  function priorityNotes(row) {
    var out = Priority.notes(row, nowMs, priorityTr())
    if (row && row.status === "unavailable") {
      for (var i = 0; i < entries.length; i++) {
        if (entries[i].id !== row.entry_id || !entries[i].error) continue
        var why = Notice.build(entries[i].error, "error")
        if (why) out.push(root.tr("notice." + why.category) + ": " + why.body)
      }
    }
    return out
  }
  // Plain-text form of a card for its accessible name: facts, then notes.
  function priorityDetail(row) {
    var lines = priorityFacts(row).map(function(f) { return f.label + ": " + f.value })
    return lines.concat(priorityNotes(row)).join("\n")
  }
  function prioritySummary(row) {
    return Priority.summary(row, nowMs, priorityTr())
  }
  function selectPriority(id) {
    for (var i = 0; i < visibleEntries.length; i++) {
      if (visibleEntries[i].id === id) { selectEntry(i); priorityOpen = false; return }
    }
  }

  readonly property int refreshIntervalSec: Math.max(30, Math.min(3600,
    Number(setting("refreshIntervalSec", 300)) || 300))
  readonly property string configuredProvider: String(setting("provider", "") || "").trim()
  readonly property string rememberedEntryId: String(setting("lastSelectedEntryId", "") || "").trim()
  readonly property bool showValue: Model.booleanSetting(setting("showValue", true), true)
  readonly property bool showProvider: Model.booleanSetting(setting("showProvider", false), false)
  readonly property bool showAll: Model.booleanSetting(setting("showAll", false), false)
  readonly property bool colorCodeUsage: Model.booleanSetting(setting("colorCodeUsage", false), false)
  readonly property bool brandColors: Model.booleanSetting(setting("brandColors", false), false)
  readonly property bool paceMarker: Model.booleanSetting(setting("paceMarker", true), true)
  readonly property string uiLocaleSetting: String(setting("uiLocale", "auto") || "auto")
  // Bind Qt.locale so Auto tracks the shell language without a restart.
  readonly property string uiLocale: I18n.resolveLocale(uiLocaleSetting, Qt.locale().name)
  readonly property string barWindow: Model.normalizeBarWindow(setting("barWindow", "auto"))
  readonly property bool showCursorModels: Model.booleanSetting(setting("showCursorModels", true), true)
  readonly property bool showCursorOther: Model.booleanSetting(setting("showCursorOther", true), true)
  readonly property bool showCursorOnDemand: Model.booleanSetting(setting("showCursorOnDemand", true), true)
  readonly property bool showCursorCredits: Model.booleanSetting(setting("showCursorCredits", true), true)
  readonly property bool showAntigravityGemini: Model.booleanSetting(setting("showAntigravityGemini", true), true)
  readonly property bool showAntigravityClaudeGpt: Model.booleanSetting(setting("showAntigravityClaudeGpt", true), true)
  readonly property int antigravityCheckThreshold: AccountsHistory.normalizeCheckThreshold(setting("antigravityCheckThreshold", 101))
  readonly property bool brandIcons: Model.booleanSetting(setting("brandIcons", true), true)
  // Without logos a tab has nothing but its name, so names always show.
  readonly property bool tabNamesSetting: Model.booleanSetting(setting("tabNames", false), false)
  readonly property bool tabNames: tabNamesSetting || !brandIcons
  // Local builds: the executables the plugin runs. No settings control on
  // purpose; set them with `omarchy bar set` (see omarchy/README.md).
  readonly property string reportBinary: String(setting("reportBinary", "ai-usagebar"))
  readonly property string tuiBinary: String(setting("tuiBinary", "ai-usagebar-tui"))
  readonly property string showAs: Model.normalizeShowAs(setting("showAs", "used"))
  readonly property var hiddenMetrics: Model.normalizeHiddenMetrics(setting("hiddenMetrics", {}))
  readonly property var visibleEntries: Model.filteredEntries(entries, configuredProvider)
  readonly property int entryIndex: Model.selectedIndex(visibleEntries, selectedEntryId)
  readonly property var entry: entryIndex >= 0 ? visibleEntries[entryIndex] : null
  readonly property string entryFetchedAt: {
    if (!entry) return ""
    return String(entry.fetched_at || "")
  }
  readonly property var shapedEntries: visibleEntries.map(function(item) {
    return Model.panelEntry(
      item,
      hiddenMetrics,
      cursorPoolFlags(),
      antigravityPoolFlags())
  })
  readonly property var hiddenBarEntries: setting("hiddenBarEntries", [])
  readonly property var barEntries: Model.barVisibleEntries(shapedEntries, hiddenBarEntries)
  readonly property var barEntry: {
    for (var i = 0; i < barEntries.length; i++)
      if (barEntries[i].id === selectedEntryId) return barEntries[i]
    return barEntries.length > 0 ? barEntries[0] : null
  }
  readonly property var barProviderChoices: visibleEntries.map(function(item) {
    return { id: item.id, name: Model.providerName(item),
      checked: !Array.isArray(hiddenBarEntries) || hiddenBarEntries.indexOf(item.id) < 0 }
  })
  readonly property var shapedEntry: entryIndex >= 0 ? shapedEntries[entryIndex] : null
  readonly property var summary: Model.headline(shapedEntry, barWindow, showAs)
  // barWindow pins the bar value and its echoes (hero value, tooltip).
  // Panel rows and alert state keep the historical highest-percent headline,
  // matching every other frontend (Waybar class, KDE isAlarming, TUI).
  // Grouped sub-rows (SuperGrok's product slices) gain a heading row here so
  // they render as a breakdown of the meter above, not peers of it.
  readonly property bool cursorEntry: isCursorEntry(entry)
  readonly property bool antigravityEntry: isAntigravityEntry(entry)
  readonly property var entrySections: entry
    ? Model.groupedSections(Model.panelEntry(
      entry,
      hiddenMetrics,
      cursorPoolFlags(),
      antigravityPoolFlags()).sections) : []
  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string xdgConfigHome: Quickshell.env("XDG_CONFIG_HOME")
    || (homeDir !== "" ? homeDir + "/.config" : "")
  readonly property string presetFilePath: xdgConfigHome !== ""
    ? xdgConfigHome + "/omarchy/presets/ai-usagebar.json" : ""
  property string savedPresetRaw: ""
  readonly property var parsedPreset: Model.parseBarPreset(savedPresetRaw)
  readonly property bool hasSavedPreset: parsedPreset.ok
  readonly property var effectiveSettingsSnapshot: ({
    provider: configuredProvider,
    refreshIntervalSec: refreshIntervalSec,
    showValue: showValue,
    brandIcons: brandIcons,
    tabNames: tabNamesSetting,
    showProvider: showProvider,
    colorCodeUsage: colorCodeUsage,
    brandColors: brandColors,
    paceMarker: paceMarker,
    showAll: showAll,
    uiLocale: uiLocaleSetting,
    barWindow: barWindow,
    showAs: showAs,
    showCursorModels: showCursorModels,
    showCursorOther: showCursorOther,
    showCursorOnDemand: showCursorOnDemand,
    showCursorCredits: showCursorCredits,
    showAntigravityGemini: showAntigravityGemini,
    showAntigravityClaudeGpt: showAntigravityClaudeGpt,
    antigravityCheckThreshold: antigravityCheckThreshold,
    showPriorities: showPriorities,
    showPriorityShortcut: showPriorityShortcut,
    recentHours: recentHours,
    priorityAlert: priorityAlert,
    alertUnusedPercent: alertUnusedPercent,
    alertHours: alertHours
  })
  readonly property bool presetDrifted: hasSavedPreset
    && !Model.barPresetMatches(root.settings, parsedPreset.values, effectiveSettingsSnapshot)
  property bool accountHistoryLoaded: false
  property bool antigravityCachePendingReload: false
  property string pendingAntigravityCacheText: ""
  property string currentAntigravityCacheRaw: ""
  property var accountHistoryState: AccountsHistory.emptyState()
  property string selectedAccountTabId: ""
  property bool editingAccountLabel: false
  property string editingAccountTargetId: ""
  property string editingAccountDraft: ""
  property string pendingDeleteAccountId: ""
  property string accountModalMode: ""
  property string accountModalTargetId: ""
  property string accountModalLabelDraft: ""
  readonly property var currentAntigravitySnapshot: AccountsHistory.parseCacheSnapshot(currentAntigravityCacheRaw)
  readonly property bool antigravityHasCache: currentAntigravitySnapshot.valid === true
  readonly property var antigravityReportEntry: {
    for (var i = 0; i < entries.length; i++)
      if (isAntigravityEntry(entries[i])) return entries[i]
    return null
  }
  readonly property bool antigravitySessionUnidentified: antigravityReportEntry !== null
    && antigravityReportEntry.error === ""
    && antigravityHasCache
    && accountHistoryLoaded
    && (accountHistoryState.activeId || "") === ""
  readonly property bool antigravityBarUnidentified: {
    if (!antigravitySessionUnidentified) return false
    if (showAll) {
      for (var i = 0; i < barEntries.length; i++)
        if (isAntigravityEntry(barEntries[i])) return true
      return false
    }
    return barEntry !== null && isAntigravityEntry(barEntry)
  }
  readonly property var antigravityAccountTabs: AccountsHistory.orderedAccounts(accountHistoryState, root.antigravityCheckThreshold, root.nowMs)
  readonly property var activeAccountTab: {
    var tabs = antigravityAccountTabs
    if (tabs.length === 0) return null
    for (var i = 0; i < tabs.length; i++)
      if (tabs[i].id === selectedAccountTabId) return tabs[i]
    return tabs[0]
  }
  readonly property var displayedEntrySections: {
    if (antigravityEntry && activeAccountTab) {
      if (!activeAccountTab.isActive)
        return AccountsHistory.buildSectionsForAccount(activeAccountTab, showAs, antigravityPoolFlags())
      if (!AccountsHistory.sectionsMatchRecord(entrySections, activeAccountTab))
        return AccountsHistory.buildSectionsForAccount(activeAccountTab, showAs, antigravityPoolFlags())
    }
    return entrySections
  }
  readonly property var metricEntries: visibleEntries.map(function(item) {
    return {
      id: item.id,
      name: Model.providerName(item),
      rows: Model.metricChoices(item, hiddenMetrics)
    }
  }).filter(function(item) { return item.rows.length > 0 })
  readonly property bool filterMiss: configuredProvider !== "" && entries.length > 0 && visibleEntries.length === 0
  readonly property bool entryAlarming: shownAlarming()
  // A cached or failed provider response stays a status line, but a report
  // that never arrived has nothing else to show on the bar.
  readonly property bool reportMissing: loadError !== "" && entries.length === 0
  readonly property bool alarming: (showAll ? shownAnyAlarming() : entryIsAlarming(barEntry))
    || reportMissing

  function tr(key, params) {
    return I18n.t(uiLocale, key, params || null)
  }

  function setUiLocale(value) {
    var next = I18n.normalizeLocaleTag(value)
    if (next === "") next = "auto"
    if (next === uiLocaleSetting) return
    persistWidgetSettings({ uiLocale: next })
  }

  function alpha(color, opacity) {
    return Qt.rgba(color.r, color.g, color.b, opacity)
  }

  function clamp(value, low, high) {
    return Math.max(low, Math.min(high, value))
  }

  function applyThemePalette(raw) {
    var parsed = Model.parseThemePalette(raw)
    hexGreen = parsed.green
    hexYellow = parsed.yellow
    hexOrange = parsed.orange
    hexRed = parsed.red
    themeGreen = hexGreen
    themeYellow = hexYellow
    themeOrange = hexOrange
    themeRed = hexRed
  }

  // critical prefers Quattro urgent (theme-linked); other rungs use colors.toml.
  // When colorCodeUsage is off, everything falls back to the bar foreground.
  function severityColorOf(severity) {
    if (!colorCodeUsage) return foreground
    if (severity === "critical") return urgent
    if (severity === "high") return themeOrange
    if (severity === "mid") return themeYellow
    if (severity === "low") return themeGreen
    return foreground
  }

  // Brand tint for a provider mark: 80% brand, 20% of `base` (the tint the
  // mark would have had). Off, or no brand colour: `base` unchanged.
  function brandTint(brandColor, base) {
    if (!brandColors) return base
    var mixed = Model.blendBrandColor(brandColor, base.r, base.g, base.b)
    return mixed ? Qt.rgba(mixed.r, mixed.g, mixed.b, 1) : base
  }

  function severityHexOf(severity) {
    if (!colorCodeUsage) return ""
    if (severity === "critical") return hexRed
    if (severity === "high") return hexOrange
    if (severity === "mid") return hexYellow
    if (severity === "low") return hexGreen
    return ""
  }

  function loadAntigravityHistory(rawText) {
    accountHistoryState = AccountsHistory.parseState(rawText)
    accountHistoryLoaded = true
    if (pendingAntigravityCacheText !== "") {
      var cached = pendingAntigravityCacheText
      pendingAntigravityCacheText = ""
      syncActiveAntigravityCache(cached)
    }
  }

  function saveAntigravityHistory() {
    if (homeDir === "") return
    antigravityHistoryFile.setText(AccountsHistory.serializeState(accountHistoryState))
  }

  function reloadAntigravityCache() {
    if (antigravityCacheFile.path === "") return
    antigravityCachePendingReload = true
    antigravityCacheFile.reload()
  }

  function syncActiveAntigravityCache(rawText) {
    antigravityCachePendingReload = false
    currentAntigravityCacheRaw = rawText || ""
    if (!rawText || rawText === "") return
    if (!accountHistoryLoaded) {
      pendingAntigravityCacheText = rawText
      return
    }
    var now = Date.now()
    nowMs = now
    var prevActive = accountHistoryState.activeId || ""
    var result = AccountsHistory.mergeActiveSnapshot(accountHistoryState, rawText, new Date(now).toISOString())
    if (result.changed) {
      accountHistoryState = result.state
      if (result.identified && (selectedAccountTabId === "" || selectedAccountTabId === prevActive))
        selectedAccountTabId = accountHistoryState.activeId || ""
      else if (!result.identified && selectedAccountTabId !== "" && !accountHistoryState.accounts[selectedAccountTabId])
        selectedAccountTabId = ""
      saveAntigravityHistory()
    } else if (result.identified && selectedAccountTabId === "" && accountHistoryState.activeId) {
      selectedAccountTabId = accountHistoryState.activeId
    }
    if (result.snapshot && antigravityReportEntry && antigravityReportEntry.error === ""
        && !AccountsHistory.sectionsMatchRecord(antigravityReportEntry.sections, result.snapshot)
        && !usageProcess.running && now - lastCacheSyncRefreshMs >= 5000) {
      lastCacheSyncRefreshMs = now
      startRefresh()
    }
    if (accountModalMode === "add" && !antigravitySessionUnidentified) {
      closeAccountModal()
    } else if (accountModalMode === "link" && accountModalTargetId !== ""
        && accountHistoryState.activeId === accountModalTargetId) {
      closeAccountModal()
    }
  }

  function snapshotResetTag(resetAt) {
    if (!resetAt) return ""
    var formatted = I18n.formatReset(resetAt, root.nowMs, root.uiLocale, "")
    if (!formatted) return ""
    var sep = formatted.indexOf(" · ")
    return sep >= 0 ? formatted.slice(sep + 3) : formatted
  }

  function snapshotSummaryText() {
    if (!antigravityHasCache || !currentAntigravitySnapshot.snapshot) return ""
    var snap = currentAntigravitySnapshot.snapshot
    var flags = antigravityPoolFlags()
    var parts = []
    function pushPart(label, pct, resetAt) {
      var text = label + " " + AccountsHistory.metricValueText(pct, showAs)
      var tag = snapshotResetTag(resetAt)
      if (tag !== "") text += " (" + tag + ")"
      parts.push(text)
    }
    if (flags.gemini !== false) {
      pushPart("Diário", snap.session_pct, snap.session_reset)
      pushPart("Semanal", snap.weekly_pct, snap.weekly_reset)
    }
    if (flags.third_party === true) {
      pushPart("3rd Diário", snap.tp_session_pct, snap.tp_session_reset)
      pushPart("3rd Semanal", snap.tp_weekly_pct, snap.tp_weekly_reset)
    }
    if (parts.length === 0) {
      pushPart("Diário", snap.session_pct, snap.session_reset)
      pushPart("Semanal", snap.weekly_pct, snap.weekly_reset)
    }
    return parts.join(" · ")
  }

  function accountModalTargetRecord() {
    if (accountModalTargetId === "" || !accountHistoryState.accounts) return null
    var id = AccountsHistory.findAccountIdByAlias(accountHistoryState.accounts, accountModalTargetId)
    return id !== "" ? accountHistoryState.accounts[id] : null
  }

  function accountModalActiveRecord() {
    var activeId = accountHistoryState.activeId || ""
    if (activeId === "" || !accountHistoryState.accounts) return null
    return accountHistoryState.accounts[activeId] || null
  }

  function openAddAccountModal() {
    if (!antigravityHasCache) return
    cancelRenameAccount()
    pendingDeleteAccountId = ""
    accountModalTargetId = ""
    accountModalLabelDraft = ""
    accountModalMode = "add"
    if (!usageProcess.running && Date.now() - lastSuccessfulMs >= 5000) startRefresh()
    Qt.callLater(function() {
      if (accountModalNameField && accountModalNameField.visible) accountModalNameField.forceActiveFocus()
    })
  }

  function openLinkAccountModal(id) {
    var targetId = String(id || "")
    if (targetId === "" || !antigravityHasCache) return
    cancelRenameAccount()
    pendingDeleteAccountId = ""
    accountModalTargetId = targetId
    accountModalLabelDraft = ""
    accountModalMode = "link"
    if (!usageProcess.running && Date.now() - lastSuccessfulMs >= 5000) startRefresh()
    Qt.callLater(function() { accountConfirmModal.forceActiveFocus() })
  }

  function openUnlinkAccountModal(id) {
    var targetId = String(id || "")
    if (targetId === "") return
    cancelRenameAccount()
    pendingDeleteAccountId = ""
    accountModalTargetId = targetId
    accountModalLabelDraft = ""
    accountModalMode = "unlink"
    Qt.callLater(function() { accountConfirmModal.forceActiveFocus() })
  }

  function closeAccountModal() {
    accountModalMode = ""
    accountModalTargetId = ""
    accountModalLabelDraft = ""
    if (opened && !settingsOpen && !priorityOpen) {
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    }
  }

  function confirmAccountModal() {
    if ((usageProcess.running || antigravityCachePendingReload)
        && (accountModalMode === "add" || accountModalMode === "link")) return
    nowMs = Date.now()
    if (accountModalMode === "add") {
      if (!antigravityHasCache) { closeAccountModal(); return }
      var addRes = AccountsHistory.addNewAccountFromSnapshot(
        accountHistoryState, currentAntigravityCacheRaw, new Date(nowMs).toISOString(), accountModalLabelDraft)
      if (addRes.changed) {
        accountHistoryState = addRes.state
        selectedAccountTabId = addRes.activeId || ""
        saveAntigravityHistory()
      }
      closeAccountModal()
      return
    }
    if (accountModalMode === "link") {
      if (!antigravityHasCache || accountModalTargetId === "") { closeAccountModal(); return }
      var linkRes = AccountsHistory.linkCurrentSnapshotToAccount(
        accountHistoryState, accountModalTargetId, currentAntigravityCacheRaw, new Date(nowMs).toISOString())
      if (linkRes.changed) {
        accountHistoryState = linkRes.state
        selectedAccountTabId = linkRes.activeId || ""
        saveAntigravityHistory()
      }
      closeAccountModal()
      return
    }
    if (accountModalMode === "unlink") {
      var prevSelected = selectedAccountTabId
      var unlinkRes = AccountsHistory.unlinkCurrentSnapshot(accountHistoryState, currentAntigravityCacheRaw)
      if (unlinkRes.changed) {
        accountHistoryState = unlinkRes.state
        if (prevSelected !== "" && !accountHistoryState.accounts[prevSelected]) {
          var remaining = AccountsHistory.orderedAccounts(accountHistoryState, root.antigravityCheckThreshold, root.nowMs)
          selectedAccountTabId = remaining.length > 0 ? remaining[0].id : ""
        }
        saveAntigravityHistory()
      }
      closeAccountModal()
    }
  }

  function selectAccountTab(id) {
    selectedAccountTabId = String(id || "")
    editingAccountLabel = false
    editingAccountTargetId = ""
    editingAccountDraft = ""
    pendingDeleteAccountId = ""
  }

  function startRenameAccount() {
    if (!activeAccountTab) return
    pendingDeleteAccountId = ""
    editingAccountTargetId = activeAccountTab.id
    editingAccountDraft = activeAccountTab.label || AccountsHistory.shortAccountId(activeAccountTab.id)
    editingAccountLabel = true
  }

  function cancelRenameAccount() {
    editingAccountLabel = false
    editingAccountTargetId = ""
    editingAccountDraft = ""
  }

  function commitRenameAccount() {
    var targetId = editingAccountTargetId !== ""
      ? editingAccountTargetId
      : (activeAccountTab ? activeAccountTab.id : "")
    if (targetId === "") {
      cancelRenameAccount()
      return
    }
    var result = AccountsHistory.renameAccount(accountHistoryState, targetId, editingAccountDraft)
    cancelRenameAccount()
    if (result.changed) {
      accountHistoryState = result.state
      saveAntigravityHistory()
    }
  }

  function requestDeleteAccount(id) {
    var targetId = String(id || "")
    if (targetId === "") return
    cancelRenameAccount()
    pendingDeleteAccountId = targetId
  }

  function cancelDeleteAccount() {
    pendingDeleteAccountId = ""
  }

  function confirmDeleteAccount(id) {
    var targetId = String(id || "")
    if (targetId === "") return
    var result = AccountsHistory.deleteAccount(accountHistoryState, targetId)
    pendingDeleteAccountId = ""
    if (result.changed) {
      accountHistoryState = result.state
      if (selectedAccountTabId === targetId) {
        var remaining = AccountsHistory.orderedAccounts(accountHistoryState)
        selectedAccountTabId = accountHistoryState.activeId !== ""
          ? accountHistoryState.activeId
          : (remaining.length > 0 ? remaining[0].id : "")
      }
      saveAntigravityHistory()
    }
  }

  function accountTypeBadgeColor(typeInfo) {
    if (!typeInfo || !typeInfo.isPaid) return dim
    if (typeInfo.key === "ultra") return themeYellow
    if (typeInfo.key === "jio") return themeGreen
    if (typeInfo.key === "pro") return Commons.Color.accent
    if (typeInfo.key === "enterprise") return themeOrange
    return themeGreen
  }

  function cycleAccountType(id) {
    if (!activeAccountTab || activeAccountTab.id !== id) return
    var nextType = AccountsHistory.nextAccountType(activeAccountTab)
    var result = AccountsHistory.setAccountType(accountHistoryState, id, nextType)
    if (result.changed) {
      accountHistoryState = result.state
      saveAntigravityHistory()
    }
  }

  function resetInactiveAccount(id) {
    var result = AccountsHistory.resetAccountLimits(accountHistoryState, id, new Date().toISOString())
    if (result.changed) {
      accountHistoryState = result.state
      saveAntigravityHistory()
    }
  }

  FileView {
    id: barPresetFile
    path: root.presetFilePath
    watchChanges: true
    printErrors: false
    atomicWrites: true
    onLoaded: root.savedPresetRaw = text()
    onFileChanged: reload()
    onLoadFailed: root.savedPresetRaw = ""
  }

  FileView {
    id: antigravityHistoryFile
    path: root.homeDir !== "" ? root.homeDir + "/.cache/ai-usagebar/antigravity/accounts-history.json" : ""
    printErrors: false
    atomicWrites: true
    onLoaded: root.loadAntigravityHistory(text())
    onLoadFailed: root.loadAntigravityHistory("")
  }

  FileView {
    id: antigravityCacheFile
    path: root.homeDir !== "" ? root.homeDir + "/.cache/ai-usagebar/antigravity/usage.json" : ""
    watchChanges: true
    printErrors: false
    onLoaded: root.syncActiveAntigravityCache(text())
    onFileChanged: root.reloadAntigravityCache()
    onLoadFailed: root.antigravityCachePendingReload = false
  }

  FileView {
    id: themeColorsFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: root.applyThemePalette(text())
    onFileChanged: reload()
    onLoadFailed: root.applyThemePalette("")
  }

  Connections {
    target: Commons.Color
    function onUrgentChanged() { themeColorsFile.reload() }
    function onAccentChanged() { themeColorsFile.reload() }
    function onForegroundChanged() { themeColorsFile.reload() }
  }

  function syncSelection() {
    if (visibleEntries.length === 0) {
      selectedEntryId = ""
      return
    }
    // The persisted choice is the source of truth. A refresh gap (fetch
    // error, sleep/wake stale list) briefly drops entries; the fallback
    // below then re-resolves to the primary and that transient selection
    // used to stick — the chosen entry came back and was ignored until a
    // shell restart. Once the remembered entry is back in the list, it wins
    // over any selection that only exists because of that gap.
    var remembered = rememberedEntryId
    if (remembered !== "") {
      for (var r = 0; r < visibleEntries.length; r++)
        if (visibleEntries[r].id === remembered) {
          selectedEntryId = remembered
          return
        }
    }
    for (var i = 0; i < visibleEntries.length; i++)
      if (visibleEntries[i].id === selectedEntryId) return
    selectedEntryId = Model.preferredEntryId(visibleEntries, primaryProvider, rememberedEntryId)
  }

  function restoreRememberedSelection() {
    if (visibleEntries.length === 0) return
    selectedEntryId = Model.preferredEntryId(visibleEntries, primaryProvider, rememberedEntryId)
  }

  function persistWidgetSettings(values) {
    // Quattro persists inline widget settings in shell.json and pushes them
    // live to every monitor. Keep every existing setting, including settings
    // introduced by future versions, and apply only the requested overrides.
    var entry = Model.settingsWithOverrides(root.settings, root.moduleName, values)
    if (!entry) return false

    // Apply locally first so controls remain responsive. Older compatible hosts
    // without updateEntryInline still retain the choice for this session.
    root.settings = entry
    if (hostWidget && "settings" in hostWidget) hostWidget.settings = entry
    if (bar && bar.shell && typeof bar.shell.updateEntryInline === "function")
      bar.shell.updateEntryInline(root.moduleName, entry)
    return true
  }

  function persistSelection(entryId) {
    if (String(entryId || "").trim() === rememberedEntryId) return
    persistWidgetSettings({ lastSelectedEntryId: entryId })
  }

  function setShowValue(enabled) {
    var next = enabled === true
    if (next === showValue) return
    persistWidgetSettings({ showValue: next })
  }

  function setShowProvider(enabled) {
    var next = enabled === true
    if (next === showProvider) return
    persistWidgetSettings({ showProvider: next })
  }

  function toggleBarProvider(entryId) {
    persistWidgetSettings({ hiddenBarEntries: Model.toggleBarEntry(hiddenBarEntries, entryId) })
  }

  function setShowAll(enabled) {
    var next = enabled === true
    if (next === showAll) return
    persistWidgetSettings({ showAll: next })
  }

  function setColorCodeUsage(enabled) {
    var next = enabled === true
    if (next === colorCodeUsage) return
    persistWidgetSettings({ colorCodeUsage: next })
  }

  function setBrandColors(enabled) {
    var next = enabled === true
    if (next === brandColors) return
    persistWidgetSettings({ brandColors: next })
  }

  function setPaceMarker(enabled) {
    var next = enabled === true
    if (next === paceMarker) return
    persistWidgetSettings({ paceMarker: next })
  }

  function setBarWindow(value) {
    var next = Model.normalizeBarWindow(value)
    if (next === barWindow) return
    persistWidgetSettings({ barWindow: next })
  }

  function setBrandIcons(enabled) {
    var next = enabled === true
    if (next === brandIcons) return
    persistWidgetSettings({ brandIcons: next })
  }

  function setTabNames(enabled) {
    var next = enabled === true
    if (next === tabNamesSetting) return
    persistWidgetSettings({ tabNames: next })
  }

  function setShowAs(value) {
    var next = Model.normalizeShowAs(value)
    if (next === showAs) return
    persistWidgetSettings({ showAs: next })
  }

  function setAntigravityCheckThreshold(value) {
    var next = AccountsHistory.normalizeCheckThreshold(value)
    if (next === antigravityCheckThreshold) return
    persistWidgetSettings({ antigravityCheckThreshold: next })
  }

  function setMetricShown(entryId, key) {
    var target = null
    for (var i = 0; i < visibleEntries.length; i++)
      if (visibleEntries[i].id === entryId) target = visibleEntries[i]
    if (!target) return
    if (!Model.canToggleMetric(target, hiddenMetrics, key)) return
    persistWidgetSettings({ hiddenMetrics: Model.toggleMetricChoice(hiddenMetrics, target, key) })
  }

  function applyBarPreset() {
    if (!parsedPreset.ok) return false
    return persistWidgetSettings(parsedPreset.values)
  }

  function saveBarPreset() {
    if (presetFilePath === "") return false
    var preset = Model.extractBarPreset(root.settings, root.moduleName, {
      barWindow: root.barWindow,
      showAntigravityGemini: root.showAntigravityGemini,
      showAntigravityClaudeGpt: root.showAntigravityClaudeGpt,
      showAs: root.showAs
    })
    var serialized = Model.serializeBarPreset(preset)
    savedPresetRaw = serialized
    barPresetFile.setText(serialized)
    return true
  }

  function isCursorEntry(item) {
    if (!item) return false
    var id = String(item.id || "")
    var at = id.indexOf("@")
    return (at < 0 ? id : id.slice(0, at)) === "cursor"
  }

  function isAntigravityEntry(item) {
    if (!item) return false
    var id = String(item.id || "")
    var at = id.indexOf("@")
    return (at < 0 ? id : id.slice(0, at)) === "antigravity"
  }

  function cursorPoolFlags() {
    return {
      models: showCursorModels,
      other: showCursorOther,
      demand: showCursorOnDemand,
      credits: showCursorCredits
    }
  }

  function antigravityPoolFlags() {
    return {
      gemini: showAntigravityGemini,
      third_party: showAntigravityClaudeGpt
    }
  }

  function cursorShownFlags() {
    var base = typeof Model.cursorBarFlags === "function"
      ? Model.cursorBarFlags(Model.windowEntry(entry, hiddenMetrics), cursorPoolFlags())
      : cursorPoolFlags()
    var flags = {
      models: base.models === true,
      other: base.other === true,
      demand: base.demand === true,
      credits: base.credits === true
    }
    // Hot reload can keep an older Model.js that has no credits flag. The
    // grant is still in the report, so the switch follows this file.
    if (base.credits === undefined)
      flags.credits = showCursorCredits && creditGrantBits(entry).length > 0
    return flags
  }

  function cursorPoolOn(id) {
    return cursorShownFlags()[id] === true
  }

  function cursorPoolCanTurnOff(id) {
    var flags = cursorShownFlags()
    if (flags[id] !== true) return false
    var count = (flags.models ? 1 : 0) + (flags.other ? 1 : 0) + (flags.demand ? 1 : 0) + (flags.credits ? 1 : 0)
    return count > 1
  }

  function cursorPoolButtons() {
    var has = typeof Model.cursorPoolPresence === "function"
      ? Model.cursorPoolPresence(Model.windowEntry(entry, hiddenMetrics))
      : { models: true, other: true, demand: true, credits: false }
    var rows = []
    if (has.models) rows.push({ poolId: "models", label: root.tr("pool.models") })
    if (has.other) rows.push({ poolId: "other", label: root.tr("pool.other") })
    if (has.demand) rows.push({ poolId: "demand", label: root.tr("pool.demand") })
    if (has.credits || creditGrantBits(entry).length > 0)
      rows.push({ poolId: "credits", label: root.tr("pool.credits") })
    return rows
  }

  function antigravityShownFlags() {
    if (typeof Model.antigravityBarFlags !== "function") return antigravityPoolFlags()
    return Model.antigravityBarFlags(Model.windowEntry(entry, hiddenMetrics), antigravityPoolFlags())
  }

  function antigravityPoolOn(id) {
    return antigravityShownFlags()[id] === true
  }

  function antigravityPoolCanTurnOff(id) {
    var flags = antigravityShownFlags()
    if (flags[id] !== true) return false
    return (flags.gemini ? 1 : 0) + (flags.third_party ? 1 : 0) > 1
  }

  function antigravityPoolButtons() {
    var has = typeof Model.antigravityPoolPresence === "function"
      ? Model.antigravityPoolPresence(Model.windowEntry(entry, hiddenMetrics))
      : { gemini: true, third_party: true }
    var rows = []
    if (has.gemini) rows.push({ poolId: "gemini", label: root.tr("pool.antigravity_gemini") })
    if (has.third_party) rows.push({ poolId: "third_party", label: root.tr("pool.antigravity_third_party") })
    return rows
  }

  function toggleCursorPool(id) {
    var saved = cursorPoolFlags()
    var shown = cursorShownFlags()
    var next = Model.toggleCursorPool(shown, id)
    // Older Model.js ignores the credits id and hands the same flags back.
    if (id === "credits" && next.credits === shown.credits) {
      next = {
        models: shown.models,
        other: shown.other,
        demand: shown.demand,
        credits: !shown.credits
      }
      if (!next.models && !next.other && !next.demand && !next.credits) return
    }
    if (next.models === shown.models && next.other === shown.other
        && next.demand === shown.demand && next.credits === shown.credits) return
    var has = typeof Model.cursorPoolPresence === "function"
      ? Model.cursorPoolPresence(entry)
      : { models: true, other: true, demand: true, credits: false }
    persistWidgetSettings({
      showCursorModels: has.models ? next.models : saved.models,
      showCursorOther: has.other ? next.other : saved.other,
      showCursorOnDemand: has.demand ? next.demand : saved.demand,
      showCursorCredits: has.credits ? next.credits : saved.credits
    })
  }

  function toggleAntigravityPool(id) {
    var saved = antigravityPoolFlags()
    var shown = antigravityShownFlags()
    var next = Model.toggleAntigravityPool(shown, id)
    if (next.gemini === shown.gemini && next.third_party === shown.third_party) return
    var has = typeof Model.antigravityPoolPresence === "function"
      ? Model.antigravityPoolPresence(entry)
      : { gemini: true, third_party: true }
    persistWidgetSettings({
      showAntigravityGemini: has.gemini ? next.gemini : saved.gemini,
      showAntigravityClaudeGpt: has.third_party ? next.third_party : saved.third_party
    })
  }

  function providerPoolButtons() {
    return antigravityEntry ? antigravityPoolButtons() : cursorPoolButtons()
  }

  function providerPoolOn(id) {
    return antigravityEntry ? antigravityPoolOn(id) : cursorPoolOn(id)
  }

  function providerPoolCanTurnOff(id) {
    return antigravityEntry ? antigravityPoolCanTurnOff(id) : cursorPoolCanTurnOff(id)
  }

  function toggleProviderPool(id) {
    if (antigravityEntry) toggleAntigravityPool(id)
    else toggleCursorPool(id)
  }

  function entryIsAlarming(item) {
    if (!item) return false
    if (isAntigravityEntry(item) && antigravitySessionUnidentified) return false
    var dual = providerDualHeadline(item)
    if (isCursorEntry(item) || isAntigravityEntry(item)) {
      if (dual) return dual.allCritical === true
    }
    return Model.isAlarming(item)
  }

  function shownAlarming() {
    return entryIsAlarming(shapedEntry)
  }

  function shownAnyAlarming() {
    for (var i = 0; i < barEntries.length; i++)
      if (entryIsAlarming(barEntries[i])) return true
    return false
  }

  function selectEntry(index) {
    if (visibleEntries.length === 0) return
    var wrapped = ((index % visibleEntries.length) + visibleEntries.length) % visibleEntries.length
    selectedEntryId = visibleEntries[wrapped].id
    persistSelection(selectedEntryId)
    if (providerList.visible) providerList.forceLayout()
    if (panelFlick) panelFlick.contentY = 0
  }

  // Wheel and middle-click belong to the bar, so they step through the
  // entries the bar is showing. The panel's left/right keys still walk every
  // tab, including a provider hidden from the bar. With nothing left on the
  // bar, the gesture keeps walking the panel.
  function selectAdjacentBarEntry(delta) {
    if (!delta || visibleEntries.length === 0) return
    if (barEntries.length === 0) {
      selectEntry(entryIndex + delta)
      return
    }
    var id = Model.adjacentBarEntryId(barEntries, selectedEntryId, delta)
    for (var i = 0; i < visibleEntries.length; i++) {
      if (visibleEntries[i].id === id) {
        selectEntry(i)
        return
      }
    }
  }

  // A bar chip stands for one entry when the bar shows several: select it,
  // then open the panel on it. The chip the panel already shows toggles
  // closed, the way the bar button does.
  function openEntry(entryId) {
    var wanted = String(entryId || "")
    for (var i = 0; i < visibleEntries.length; i++) {
      if (visibleEntries[i].id !== wanted) continue
      if (opened && i === entryIndex && !priorityOpen) {
        close()
        return
      }
      priorityOpen = false
      selectEntry(i)
      open()
      return
    }
    open()
  }

  function startRefresh() {
    if (usageProcess.running) {
      refreshQueued = true
      return
    }
    refreshQueued = false
    commandStdout = ""
    commandStderr = ""
    if (entries.length === 0) loading = true
    usageProcess.running = true
  }

  function finishRefresh() {
    var parsed = Model.parseReport(commandStdout)
    if (parsed.ok) {
      var priorityReport = JSON.parse(commandStdout)
      var alert = priorityReport.priority_alert || {}
      var current = priorityReport.priority_recent_hours === recentHours
        && alert.unused_percent === alertUnusedPercent && alert.hours === alertHours
      ranking = current ? (priorityReport.ranking || []) : []
      priorityHistoryAvailable = priorityReport.priority_history_available !== false
      primaryProvider = parsed.primary
      entries = parsed.entries
      loadError = ""
      var refreshedAt = Date.now()
      lastSuccessfulMs = refreshedAt
      nowMs = refreshedAt
      syncSelection()
    } else {
      ranking = []
      var detail = commandStderr.trim()
      loadError = lastExitCode === 127
        ? Model.launchErrorMessage(lastExitCode, detail)
        : (detail !== "" ? Model.errorMessage(detail) : parsed.error)
    }
    loading = false
    root.reloadAntigravityCache()
    if (refreshQueued) Qt.callLater(startRefresh)
  }

  function refresh() { startRefresh() }

  function openSettings() {
    settingsOpen = true
    cursorActive = false
    if (panelFlick) panelFlick.contentY = 0
    Qt.callLater(function() { settingsView.forceActiveFocus() })
  }

  function closeSettings() {
    settingsOpen = false
    if (panelFlick) panelFlick.contentY = 0
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function openTerminalSettings() {
    if (hostWidget && typeof hostWidget.launchDashboard === "function")
      hostWidget.launchDashboard()
    else if (bar)
      bar.run("omarchy-launch-floating-terminal-with-presentation " + Util.shellQuote(root.tuiBinary))
  }

  function openNousLogin() {
    if (bar && typeof bar.run === "function")
      bar.run("omarchy-launch-floating-terminal-with-presentation " + Util.shellQuote(root.reportBinary) + " auth nous login")
  }

  function openCopilotLogin() {
    if (bar && typeof bar.run === "function")
      bar.run("omarchy-launch-floating-terminal-with-presentation gh auth login --web")
  }

  function switchPanel(direction) {
    if (bar && typeof bar.switchPanelFrom === "function")
      return bar.switchPanelFrom(barIdentity, direction)
    return false
  }

  function statusMessage() {
    if (filterMiss) return root.tr("status.filter_miss", { id: configuredProvider })
    if (entry && entry.error !== "") return entry.error
    if (loadError !== "") return entries.length > 0
      ? root.tr("status.refresh_failed", { error: loadError })
      : loadError
    if (entry && entry.stale) return root.tr("status.cached")
    return ""
  }

  // Structured form of statusMessage() for NoticeCard: same precedence, plus
  // a category for the title and a copyable fix when the text names one.
  function statusNotice() {
    if (filterMiss) return Notice.build(statusMessage(), "error", "filter")
    if (entry && entry.error !== "") return Notice.build(entry.error, "error")
    if (loadError !== "") return Notice.build(loadError, "error",
      entries.length > 0 ? "refresh" : (lastExitCode === 127 ? "missing" : ""))
    if (entry && entry.stale) return Notice.build(root.tr("status.cached"), "info", "cached")
    return null
  }

  function copyToClipboard(text) {
    if (bar && typeof bar.run === "function")
      bar.run("printf %s " + Util.shellQuote(String(text)) + " | wl-copy")
  }

  readonly property string heroValue: !settingsOpen && !priorityOpen && entry && entry.error === ""
    && summary.text !== "Ready" && summary.text !== root.tr("ready")
    ? Model.autoTextSafe(panelHeadline(shapedEntry)) : ""
  readonly property color heroValueColor: colorCodeUsage
    ? severityColorOf(summary.severity || "")
    : ((summary.severity || "") === "critical" ? urgent : foreground)

  function heroMeta() {
    if (!entry) return loading ? root.tr("hero.loading") : root.tr("hero.usage_report")
    if (entry.error !== "") {
      var why = Notice.build(entry.error, "error")
      return why ? root.tr("notice." + why.category) : root.tr("hero.provider_unavailable")
    }
    var text = entry.plan || root.tr("hero.usage_limits")
    if (entry.stale) text += " · " + root.tr("tip.cached")
    return Model.autoTextSafe(text)
  }

  // A credit grant is a metric beside the two model pools. The bar and its
  // hover read it here, so a headline that only knows the pools still shows it.
  function creditGrantBits(item) {
    var sections = item && item.sections ? item.sections : []
    var bits = []
    for (var i = 0; i < sections.length; i++) {
      var row = sections[i]
      if (!row || row.type !== "metric") continue
      var label = String(row.label || "")
      if (label === "" || label === "Cursor Models" || label === "Other Models") continue
      if (row.percent === null || row.percent === undefined || row.percent === "") continue
      bits.push({
        text: Model.percentText(row.percent, showAs),
        line: label + " · " + Model.percentText(row.percent, showAs),
        severity: row.severity || "low"
      })
    }
    return bits
  }

  function withCreditGrants(pools, item) {
    if (!pools || !showCursorCredits) return pools
    var grants = creditGrantBits(item)
    if (grants.length === 0) return pools
    var text = String(pools.text || "")
    var tooltip = String(pools.tooltip || pools.text || "")
    var segments = pools.segments ? pools.segments.slice() : []
    var tooltipRows = pools.tooltipRows ? pools.tooltipRows.slice() : []
    if (tooltipRows.length === 0 && tooltip !== "") {
      var prior = tooltip.split("\n")
      for (var p = 0; p < prior.length; p++) {
        var priorLine = prior[p].trim()
        if (priorLine !== "") tooltipRows.push({ text: priorLine, severity: pools.severity || "low" })
      }
    }
    var added = false
    for (var i = 0; i < grants.length; i++) {
      var bit = grants[i]
      var name = bit.line.split(" · ")[0]
      if (tooltip.indexOf(name + " · ") >= 0) continue
      added = true
      text = text === "" ? bit.text : text + " · " + bit.text
      tooltip = tooltip === "" ? bit.line : tooltip + "\n" + bit.line
      if (segments.length > 0) {
        segments.push({ text: " · ", severity: "" })
        segments.push({ text: bit.text, severity: bit.severity })
      }
      tooltipRows.push({ text: bit.line, severity: bit.severity })
    }
    if (!added) return pools
    return {
      text: text,
      tooltip: tooltip,
      severity: pools.severity,
      allCritical: pools.allCritical === true,
      segments: segments,
      tooltipRows: tooltipRows
    }
  }

  function providerDualHeadline(item) {
    if (isAntigravityEntry(item) && typeof Model.antigravityDualHeadline === "function")
      return Model.antigravityDualHeadline(item, antigravityPoolFlags(), showAs, barWindow)
    if (isCursorEntry(item) && typeof Model.cursorDualHeadline === "function")
      return Model.cursorDualHeadline(item, cursorPoolFlags(), showAs)
    return null
  }

  function cursorPools(item) {
    var pools = null
    if (typeof Model.cursorDualHeadline === "function") {
      var dual = Model.cursorDualHeadline(item, cursorPoolFlags(), showAs)
      if (dual && dual.text) pools = {
        text: dual.text,
        tooltip: dual.tooltip || dual.text,
        severity: dual.severity,
        allCritical: dual.allCritical === true,
        segments: dual.segments || [],
        tooltipRows: dual.tooltipRows || []
      }
    }
    if (!pools && item) {
      var id = String(item.id || "")
      var at = id.indexOf("@")
      if ((at < 0 ? id : id.slice(0, at)) === "cursor") {
        var sections = item.sections || []
        var auto = null
        var api = null
        for (var i = 0; i < sections.length; i++) {
          var row = sections[i]
          if (!row || row.type !== "metric") continue
          if (row.label === "Cursor Models") auto = row.percent
          else if (row.label === "Other Models") api = row.percent
        }
        if (auto !== null && api !== null && auto !== undefined && api !== undefined) {
          // This branch exists for a STALE Model.js during a plugin hot
          // reload, so it must not call any Model.* helper the fresh panel
          // code expects — percentText included. Format locally.
          var fmt = function(p) {
            var v = (showAs === "left") ? (100 - p) : p
            return v + "%"
          }
          pools = {
            text: fmt(auto) + " · " + fmt(api),
            tooltip: "Cursor Models " + fmt(auto)
              + " · Other Models " + fmt(api),
            segments: [],
            tooltipRows: []
          }
        }
      }
    }
    return withCreditGrants(pools, item)
  }

  function providerPools(item) {
    if (!isAntigravityEntry(item)) return cursorPools(item)
    var dual = providerDualHeadline(item)
    return dual && dual.text ? {
      text: dual.text,
      tooltip: dual.tooltip || dual.text,
      severity: dual.severity,
      allCritical: dual.allCritical === true,
      segments: dual.segments || [],
      tooltipRows: dual.tooltipRows || []
    } : null
  }

  function panelHeadline(item) {
    var dual = providerDualHeadline(item)
    if ((isCursorEntry(item) || isAntigravityEntry(item)) && dual && dual.text) return dual.text
    return usageText(item, false)
  }

  function usageText(item, rich) {
    var pools = providerPools(item)
    if (pools) return rich ? pools.tooltip : pools.text
    var head = Model.headline(item, barWindow, showAs)
    return rich ? (head.tooltip || head.text) : head.text
  }

  function shownEntries() {
    if (showAll) return barEntries
    return barEntry ? [barEntry] : []
  }

  readonly property var barChips: labeledChips()

  function labeledChips() {
    var chips = Model.barChips(
      barEntries, barEntry, showAll, showValue, showProvider, loading, alarming, vertical,
      barWindow, showAs, brandIcons)
    if (!showValue || vertical) return chips
    var rows = shownEntries()
    var next = []
    for (var i = 0; i < chips.length; i++) {
      var chip = chips[i]
      if (i < rows.length && isAntigravityEntry(rows[i]) && root.antigravitySessionUnidentified && chip.label !== "!") {
        var qPrefix = ""
        if (showProvider || chip.labelOnly === true) {
          var qProvider = Model.providerShort(rows[i])
          if (qProvider !== "") qPrefix = qProvider + " "
        }
        next.push({
          id: chip.id,
          brand: chip.brand,
          brandColor: chip.brandColor || "",
          icon: chip.icon,
          labelOnly: chip.labelOnly,
          label: qPrefix + "?",
          providerPrefix: qPrefix,
          questionBadge: true,
          questionText: "?",
          alarming: false,
          severity: "",
          segments: []
        })
        continue
      }
      var pools = i < rows.length ? providerPools(rows[i]) : null
      if (!pools || chip.label === "!") {
        if (chip.label === "!" || i >= rows.length) {
          next.push(chip)
          continue
        }
        // Non-Cursor chips: headline severity drives icon RAG when colour-coding is on.
        var head = Model.headline(rows[i], barWindow, showAs)
        next.push({
          id: chip.id,
          brand: chip.brand,
          brandColor: chip.brandColor || "",
          icon: chip.icon,
          labelOnly: chip.labelOnly,
          label: chip.label,
          providerPrefix: "",
          alarming: chip.alarming,
          severity: head && head.severity ? head.severity : "",
          segments: chip.segments || []
        })
        continue
      }
      var label = pools.text
      var providerPrefix = ""
      if (showProvider || chip.labelOnly === true) {
        var provider = Model.providerShort(rows[i])
        if (provider !== "") {
          label = provider + " " + label
          providerPrefix = provider + " "
        }
      }
      var segs = pools.segments || []
      // Cursor icon chrome (classic): allCritical. RAG icon uses severity
      // (worst / max-used among visible pools — status highest-severity rule).
      var chipAlarm = chip.alarming
      if (pools.allCritical === true || pools.allCritical === false) {
        chipAlarm = pools.allCritical === true
      } else if (pools.severity === "low" || pools.severity === "mid" || pools.severity === "high"
          || pools.severity === "critical") {
        chipAlarm = pools.severity === "critical"
      }
      next.push({
        id: chip.id,
        brand: chip.brand,
        brandColor: chip.brandColor || "",
        icon: chip.icon,
        labelOnly: chip.labelOnly,
        label: label,
        providerPrefix: providerPrefix,
        alarming: chipAlarm,
        severity: pools.severity || "",
        segments: segs
      })
    }
    return next
  }

  function barText() {
    if (showAll)
      return Model.barStrip(barEntries, alarming, vertical, showValue, showProvider, loading,
        barWindow, showAs)
    var value = barEntry ? usageText(barEntry, false) : ""
    return Model.barLabel(alarming, vertical, showValue, loading,
      barEntry !== null, value, showProvider ? Model.providerShort(barEntry) : "",
      Model.providerIcon(barEntry))
  }

  function tooltipLines(item) {
    var raw = String(usageText(item, true) || "").split("\n")
    var lines = []
    for (var i = 0; i < raw.length; i++) {
      var line = Model.autoTextSafe(raw[i]).trim()
      if (line !== "") lines.push(line)
    }
    return lines
  }

  // Colored hover rows when Cursor (or showAll) exposes per-pool severity.
  function tooltipRows() {
    function rowsFor(item) {
      if (isAntigravityEntry(item) && root.antigravitySessionUnidentified) {
        return [
          { text: "Antigravity · Conta atual não identificada", severity: "mid" },
          { text: "Clique para adicionar ou vincular a uma conta", severity: "" }
        ]
      }
      var pools = providerPools(item)
      if (pools && pools.tooltipRows && pools.tooltipRows.length > 0) {
        var out = []
        for (var r = 0; r < pools.tooltipRows.length; r++) {
          var row = pools.tooltipRows[r]
          var text = ""
          if (row.pool)
            text = I18n.tipPoolLine(root.uiLocale, row.pool, Model.shownPercent(row.percent, root.showAs))
          else
            text = Model.autoTextSafe(row.text || "").trim()
          if (text === "") continue
          if (item && item.stale && r === pools.tooltipRows.length - 1)
            text += " · " + root.tr("tip.cached")
          out.push({ text: text, severity: row.severity || "low" })
        }
        return out
      }
      var lines = tooltipLines(item)
      if (lines.length === 0) return []
      var head = Model.headline(item, barWindow, showAs)
      var sev = head && head.severity ? head.severity : "low"
      if (lines.length > 1) {
        var multi = []
        for (var i = 0; i < lines.length; i++) {
          var bit = lines[i]
          if (item && item.stale && i === lines.length - 1) bit += " · " + root.tr("tip.cached")
          multi.push({ text: bit, severity: sev })
        }
        return multi
      }
      var single = Model.providerName(item)
      if (lines.length === 1) single += " · " + lines[0]
      if (item && item.stale) single += " · " + root.tr("tip.cached")
      return [{ text: single, severity: sev }]
    }

    if (showAll && barEntries.length > 0) {
      var chips = []
      for (var e = 0; e < barEntries.length; e++) {
        var chunk = rowsFor(barEntries[e])
        for (var c = 0; c < chunk.length; c++) chips.push(chunk[c])
      }
      return chips
    }
    if (!entry) {
      var msg = Model.autoTextSafe(statusMessage() || root.tr("app.name"))
      return msg !== "" ? [{ text: msg, severity: "" }] : []
    }
    return barEntry ? rowsFor(barEntry) : [{ text: root.tr("providers.none_shown"), severity: "" }]
  }

  readonly property var ragTooltipRows: tooltipRows()
  readonly property string plainTooltipText: {
    var rows = ragTooltipRows
    if (rows.length > 0) {
      var lines = []
      for (var i = 0; i < rows.length; i++) {
        var text = String((rows[i] && rows[i].text) || "").trim()
        if (text !== "") lines.push(text)
      }
      if (lines.length > 0) return lines.join("\n")
    }
    return Model.autoTextSafe(statusMessage() || root.tr("app.name"))
  }

  onEntriesChanged: Qt.callLater(syncSelection)
  onConfiguredProviderChanged: Qt.callLater(syncSelection)
  onRememberedEntryIdChanged: Qt.callLater(restoreRememberedSelection)
  onOpenedChanged: {
    if (opened) {
      cursorActive = false
      nowMs = Date.now()
      if (panelFlick) panelFlick.contentY = 0
      root.reloadAntigravityCache()
      if (!usageProcess.running && (lastSuccessfulMs === 0 || nowMs - lastSuccessfulMs >= 10000))
        startRefresh()
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    } else {
      settingsOpen = false
      priorityOpen = false
      accountModalMode = ""
      accountModalTargetId = ""
      accountModalLabelDraft = ""
    }
  }

  Timer {
    interval: root.refreshIntervalSec * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.startRefresh()
  }

  Timer {
    interval: 10000
    running: root.opened
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  Process {
    id: usageProcess
    running: false
    // /usr/bin/env always starts on Omarchy and reports a missing ai-usagebar
    // as exit 127. Keep the command as structured argv: no shell is needed.
    // Priorities are opt-in on the CLI too: without them the report (and the
    // local history it would record) is exactly what every other reader sees.
    command: ["/usr/bin/env", root.reportBinary, "usage", "--json"].concat(root.showPriorities
      ? ["--priorities", "--recent-hours", String(root.recentHours),
        "--alert-unused-percent", String(root.alertUnusedPercent), "--alert-hours", String(root.alertHours)]
      : [])

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.commandStdout = text
      }
    }

    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.commandStderr = text
    }

    onExited: function(exitCode) {
      root.lastExitCode = exitCode
      // Let both waitForEnd collectors publish their buffers first.
      Qt.callLater(function() { root.finishRefresh() })
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    readonly property real accountModalExtraHeight: root.accountModalMode !== ""
      ? Math.max(0, accountConfirmModal.implicitHeight + Style.space(24) - (column.implicitHeight + viewFooter.reserved))
      : 0
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(column.implicitHeight + viewFooter.reserved + accountModalExtraHeight, Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      // Native form controls own Tab/Enter/Esc while settings or modal are open.
      blocked: root.settingsOpen || root.priorityOpen || root.accountModalMode !== ""

      onMoveRequested: function(dx, dy) {
        if (!root.settingsOpen && !root.priorityOpen && root.accountModalMode === "" && dx !== 0) {
          root.cursorActive = true
          root.selectEntry(root.entryIndex + dx)
        }
        if (dy !== 0 && root.accountModalMode === "")
          panelFlick.contentY = root.clamp(panelFlick.contentY + dy * Style.space(96), 0,
            Math.max(0, panelFlick.contentHeight - panelFlick.height))
      }
      onActivateRequested: if (!root.settingsOpen && root.accountModalMode === "") root.refresh()
      onCloseRequested: root.accountModalMode !== ""
        ? root.closeAccountModal()
        : (root.settingsOpen ? root.closeSettings() : (root.priorityOpen ? root.priorityOpen = false : root.close()))
      onTabRequested: function(direction) { if (root.accountModalMode === "") root.switchPanel(direction) }
      onTextKey: function(text) {
        if (root.accountModalMode !== "") return
        if (!root.settingsOpen && (text === "r" || text === "R")) root.refresh()
        else if (!root.settingsOpen && (text === "s" || text === "S")) root.openSettings()
        else if (!root.settingsOpen && (text === "p" || text === "P")) root.openPriorities()
      }

      Item {
        id: panelMainContent
        anchors.fill: parent
        layer.enabled: root.accountModalMode !== ""
        layer.effect: MultiEffect {
          blurEnabled: true
          blur: 0.78
          blurMax: 18
          autoPaddingEnabled: false
        }

        // The optional priorities module is a second view of the same data, not
        // an action: a native view switcher pinned to the panel's bottom edge,
        // outside the scrolling content, so it stays visible on long reports.
        // The header keeps refresh/settings untouched; the footer disappears
        // with the module.
        Column {
          id: viewFooter
          readonly property real reserved: visible ? implicitHeight : 0
          visible: root.showPriorities && !root.settingsOpen
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          topPadding: Style.space(10)
          spacing: Style.space(10)

          PanelSeparator {
            foreground: root.foreground
          }

          ButtonGroup {
            id: viewSwitcher
            anchors.horizontalCenter: parent.horizontalCenter
            focusable: false
            value: root.priorityOpen ? "priorities" : "usage"
            // One glyph per view: a speedometer for usage, the numbered list
            // for the ranked priorities, the bar's alert while a quota is urgent.
            options: [
              { value: "usage", label: root.tr("view.usage"), icon: "󰓅" },
              { value: "priorities", label: root.tr("priority.title"),
                icon: root.urgentPriority ? "󰀦" : "󰉻",
                tooltip: root.urgentPriority ? root.tr("priority.alert_tip", { name: root.urgentPriority.name }) : "" }
            ]
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onChanged: function(view) { view === "priorities" ? root.openPriorities() : root.priorityOpen = false }
          }
        }

        Flickable {
          id: panelFlick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: viewFooter.visible ? viewFooter.top : parent.bottom
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        WheelHandler {
          target: null
          enabled: panelFlick.interactive
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: function(event) {
            if (event.pixelDelta.y === 0 && event.angleDelta.y === 0) {
              event.accepted = false
              return
            }
            // Keep touchpad motion smooth while covering more of the long settings form.
            var delta = event.pixelDelta.y !== 0
              ? event.pixelDelta.y * 5
              : event.angleDelta.y / 120 * Style.space(144)
            panelFlick.contentY = root.clamp(panelFlick.contentY - delta,
              0, Math.max(0, panelFlick.contentHeight - panelFlick.height))
          }
        }

        Column {
          id: column
          // The provider tabs are bordered buttons, and the first one in each
          // row sits flush against this Flickable's clip edge. At fractional
          // device scales (a 1.25 monitor scale, the shell font at its 12px
          // base) Qt snaps the 1px border to a device pixel that the clip
          // discards, so that tab renders with three borders. Keep a hairline
          // of slack on both sides so no control sits exactly on the clip
          // boundary. (#231)
          x: Style.spacing.hairline
          width: panelFlick.width - Style.spacing.hairline * 2
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: root.priorityOpen ? root.tr("priority.title") : root.settingsOpen ? root.tr("hero.settings")
              : (root.entry ? Model.providerName(root.entry) : root.tr("app.name"))
            meta: root.priorityOpen ? root.tr("priority.meta") : root.settingsOpen ? root.tr("hero.settings_meta") : root.heroMeta()
            // The headline value renders beside the header actions
            // (heroValue), on their line, instead of in the hero's bordered
            // detail pill. An error has no figure: the badge beside refresh
            // names it instead of an untranslated "Error" pill.
            foreground: root.foreground
            fontFamily: root.fontFamily

            iconComponent: Component {
              BrandMark {
                brand: root.priorityOpen || root.settingsOpen || !root.brandIcons ? "" : Model.brandIconFile(root.entry)
                fallback: root.priorityOpen ? "󰉻" : root.settingsOpen ? "󰒓"
                  : (root.brandIcons ? Model.providerIcon(root.entry) : "󰚩")
                // Colour-coding: full RAG from worst pool. Off: same aggregate,
                // binary foreground vs urgent when worst is critical.
                // A severity tint wins over the brand colour; the brand
                // colour only replaces the plain foreground.
                foreground: root.colorCodeUsage
                  ? ((root.summary.severity || "") !== ""
                    ? root.severityColorOf(root.summary.severity)
                    : root.brandTint(root.entry ? root.entry.brandColor : "", root.foreground))
                  : ((root.summary.severity || "") === "critical"
                    ? root.urgent
                    : root.brandTint(root.entry ? root.entry.brandColor : "", root.foreground))
                fontFamily: root.fontFamily
                fontSize: Style.font.display
              }
            }

            trailingControl: Component {
              Row {
                spacing: Style.space(4)

                // Headline value, figure first and % lighter, centred on the
                // same line as refresh/settings.
                Row {
                  readonly property var parts: Model.valueParts(root.heroValue)
                  readonly property bool single: root.heroValue.indexOf("·") < 0
                  visible: root.heroValue !== "" && !(root.antigravityEntry && root.antigravitySessionUnidentified)
                  anchors.verticalCenter: parent.verticalCenter
                  rightPadding: Style.space(6)
                  Accessible.name: root.heroValue

                  Text {
                    id: heroFigure
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: parent.single ? parent.parts.prefix + parent.parts.figure : root.heroValue
                    color: root.heroValueColor
                    font.family: root.fontFamily
                    font.pixelSize: parent.single ? Style.font.heading : Style.font.bodySmall
                    font.bold: true
                  }
                  Text {
                    visible: parent.single && text !== ""
                    anchors.baseline: heroFigure.baseline
                    textFormat: Text.PlainText
                    text: parent.parts.unit + parent.parts.suffix
                    color: root.heroValueColor
                    opacity: 0.6
                    font.family: root.fontFamily
                    font.pixelSize: heroFigure.font.pixelSize
                  }
                }

                // Badge de conta atual não identificada no lugar do percentual do topo.
                BorderSurface {
                  id: unknownAccountBadge
                  visible: !root.settingsOpen && !root.priorityOpen
                    && root.antigravityEntry && root.antigravityEntry.error === ""
                    && root.antigravitySessionUnidentified
                  anchors.verticalCenter: parent.verticalCenter
                  implicitWidth: Math.max(unknownBadgeLabel.implicitWidth + Style.space(14), Style.spacing.controlHeight)
                  implicitHeight: Style.spacing.controlHeight
                  radius: Style.cornerRadius
                  color: root.alpha(root.themeYellow, unknownBadgeHover.hovered ? 0.24 : 0.14)
                  borderSpec: Border.flat(root.alpha(root.themeYellow, 0.7), 1)
                  Accessible.role: Accessible.Button
                  Accessible.name: "Conta atual não identificada"

                  Text {
                    id: unknownBadgeLabel
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: "?"
                    color: root.themeYellow
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }

                  HoverHandler { id: unknownBadgeHover; cursorShape: Qt.PointingHandCursor }
                  TapHandler { onTapped: if (panelFlick) panelFlick.contentY = 0 }
                  PanelToolTip {
                    visible: unknownBadgeHover.hovered
                    text: "Conta atual não identificada — adicione como nova ou vincule abaixo"
                  }
                }

                // Compact error badge beside refresh/settings: the category's
                // icon and a one-word label in the urgent colour. The full
                // notice sits below the tabs.
                BorderSurface {
                  id: errorBadge
                  readonly property var notice: root.statusNotice()
                  visible: !root.settingsOpen && !root.priorityOpen && notice !== null && notice.kind === "error"
                  anchors.verticalCenter: parent.verticalCenter
                  implicitWidth: badgeRow.implicitWidth + Style.space(14)
                  implicitHeight: Style.spacing.controlHeight
                  radius: Style.cornerRadius
                  color: root.alpha(root.urgent, badgeHover.hovered ? 0.2 : 0.12)
                  borderSpec: Border.flat(root.alpha(root.urgent, 0.55), 1)
                  Accessible.role: Accessible.Button
                  Accessible.name: notice ? root.tr("notice." + notice.category) : ""

                  Row {
                    id: badgeRow
                    anchors.centerIn: parent
                    spacing: Style.space(5)
                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      textFormat: Text.PlainText
                      text: Notice.glyph(errorBadge.notice)
                      color: root.urgent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                    }
                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      textFormat: Text.PlainText
                      text: errorBadge.notice ? root.tr("notice.short." + errorBadge.notice.category) : ""
                      color: root.urgent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  HoverHandler { id: badgeHover; cursorShape: Qt.PointingHandCursor }
                  TapHandler { onTapped: if (panelFlick) panelFlick.contentY = 0 }
                  PanelToolTip {
                    visible: badgeHover.hovered
                    text: errorBadge.notice ? root.tr("notice." + errorBadge.notice.category) : ""
                  }
                }

                PanelActionButton {
                  visible: !root.settingsOpen
                  iconText: "󰑐"
                  tooltipText: root.tr("action.refresh")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  enabled: !usageProcess.running
                  onClicked: root.refresh()
                }

                PanelActionButton {
                  iconText: root.settingsOpen ? "󰁍" : "󰒓"
                  tooltipText: root.settingsOpen ? root.tr("action.back") : root.tr("action.settings")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: { root.priorityOpen = false; root.settingsOpen ? root.closeSettings() : root.openSettings() }
                }
              }
            }
          }

          Text {
            visible: root.settingsOpen
            width: parent.width
            text: root.tr("hero.settings_detail")
            textFormat: Text.PlainText
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          SettingsView {
            id: settingsView
            visible: root.settingsOpen
            width: parent.width
            foreground: root.foreground
            urgent: root.urgent
            fontFamily: root.fontFamily
            binaryPath: root.reportBinary
            recentHours: root.recentHours
            onRecentHoursRequested: function(hours) { root.setRecentHours(hours) }
            priorityAlert: root.priorityAlert
            alertUnusedPercent: root.alertUnusedPercent
            alertHours: root.alertHours
            onPriorityAlertRequested: function(enabled) { root.persistWidgetSettings({priorityAlert: enabled}) }
            onAlertUnusedPercentRequested: function(value) { root.persistWidgetSettings({alertUnusedPercent: Priority.normalizeAlertPercent(value)}) }
            onAlertHoursRequested: function(value) { root.persistWidgetSettings({alertHours: Priority.normalizeAlertHours(value)}) }
            showPriorities: root.showPriorities
            showPriorityShortcut: root.showPriorityShortcut
            onShowPrioritiesRequested: function(enabled) { root.persistWidgetSettings({showPriorities: enabled}) }
            onShowPriorityShortcutRequested: function(enabled) { root.persistWidgetSettings({showPriorityShortcut: enabled}) }
            onOpenPrioritiesRequested: root.openPriorities()
            showValue: root.showValue
            showProvider: root.showProvider
            showAll: root.showAll
            colorCodeUsage: root.colorCodeUsage
            brandColors: root.brandColors
            paceMarker: root.paceMarker
            uiLocale: root.uiLocale
            uiLocaleSetting: root.uiLocaleSetting
            barWindow: root.barWindow
            showAs: root.showAs
            antigravityCheckThreshold: root.antigravityCheckThreshold
            brandIcons: root.brandIcons
            tabNames: root.tabNamesSetting
            hasSavedPreset: root.hasSavedPreset
            presetDrifted: root.presetDrifted
            barProviderChoices: root.barProviderChoices
            onBarProviderToggleRequested: function(entryId) { root.toggleBarProvider(entryId) }
            metricEntries: root.metricEntries
            onSaved: root.startRefresh()
            onApplyPresetRequested: root.applyBarPreset()
            onSavePresetRequested: root.saveBarPreset()
            onShowValueRequested: function(enabled) { root.setShowValue(enabled) }
            onShowProviderRequested: function(enabled) { root.setShowProvider(enabled) }
            onShowAllRequested: function(enabled) { root.setShowAll(enabled) }
            onColorCodeUsageRequested: function(enabled) { root.setColorCodeUsage(enabled) }
            onBrandColorsRequested: function(enabled) { root.setBrandColors(enabled) }
            onPaceMarkerRequested: function(enabled) { root.setPaceMarker(enabled) }
            onUiLocaleRequested: function(value) { root.setUiLocale(value) }
            onBarWindowRequested: function(value) { root.setBarWindow(value) }
            onShowAsRequested: function(value) { root.setShowAs(value) }
            onAntigravityCheckThresholdRequested: function(value) { root.setAntigravityCheckThreshold(value) }
            onMetricToggleRequested: function(entryId, key) { root.setMetricShown(entryId, key) }
            onBrandIconsRequested: function(enabled) { root.setBrandIcons(enabled) }
            onTabNamesRequested: function(enabled) { root.setTabNames(enabled) }
            onFallbackRequested: root.openTerminalSettings()
            onNousLoginRequested: root.openNousLogin()
            onCopilotLoginRequested: root.openCopilotLogin()
            onCloseRequested: root.closeSettings()
          }

          Column {
            id: prioritySection
            focus: visible
            Keys.onEscapePressed: root.priorityOpen = false
            onVisibleChanged: if (visible) Qt.callLater(function() { prioritySection.forceActiveFocus() })
            visible: root.priorityOpen && !root.settingsOpen
            width: parent.width
            spacing: Style.space(8)
            Repeater {
              model: root.ranking
              PriorityCard {
                required property var modelData
                required property int index
                width: prioritySection.width
                row: modelData
                rank: index + 1
                summary: root.prioritySummary(modelData)
                facts: root.priorityFacts(modelData)
                notes: root.priorityNotes(modelData)
                rationale: root.priorityDetail(modelData)
                statusText: root.tr("priority." + Priority.stateKey(modelData))
                limitsText: root.tr("priority.view_limits")
                urgent: Priority.stateKey(modelData) === "urgent"
                urgentColor: root.themeRed
                foreground: root.foreground
                fontFamily: root.fontFamily
                onLimitsRequested: root.selectPriority(modelData.entry_id)
              }
            }
            Text {
              width: parent.width
              text: root.ranking.length > 0 ? root.tr("priority.hint")
                : root.tr(root.loading ? "priority.loading" : "priority.empty")
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // Providers wrap into additional rows instead of being clipped by
          // the panel edge once there are more configured entries than fit
          // on one line — a fixed-width ListView silently hid entries past
          // the visible edge, with no way to reach them (see #173).
          //
          // The tabs share one width — the widest logo + name — and the rows
          // are balanced (five providers read 3 + 2, never 4 + 1), so the
          // logos line up in columns instead of a ragged run of text pills.
          Flow {
            id: providerList
            visible: !root.settingsOpen && !root.priorityOpen && root.visibleEntries.length > 1
            width: parent.width
            height: visible ? implicitHeight : 0
            flow: Flow.LeftToRight
            spacing: Style.spacing.md

            readonly property real markSize: root.tabNames ? Style.font.bodySmall + Style.space(2) : Style.font.body + Style.space(4)
            readonly property real naturalWidth: {
              var widest = 0
              for (var i = 0; root.tabNames && i < root.visibleEntries.length; i++)
                widest = Math.max(widest, tabMetrics.advanceWidth(Model.providerName(root.visibleEntries[i])))
              var mark = root.brandIcons ? markSize + Style.spacing.controlGap : 0
              if (!root.tabNames) mark = markSize
              return Math.ceil(widest + mark + Style.spacing.controlPaddingX * 2 + Style.space(4))
            }
            readonly property int columns: {
              var n = root.visibleEntries.length
              var fit = Math.max(1, Math.floor((width + spacing) / (naturalWidth + spacing)))
              var rows = Math.ceil(n / Math.min(n, fit))
              return Math.max(1, Math.ceil(n / rows))
            }
            readonly property real tabWidth: Math.floor((width - spacing * (columns - 1)) / columns)

            FontMetrics {
              id: tabMetrics
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            Repeater {
              model: root.visibleEntries

              delegate: Button {
                id: providerTab
                required property var modelData
                required property int index
                readonly property color tint: selected
                  ? Style.selectedStateColor(root.foreground, Commons.Color.accent) : root.foreground

                height: Style.spacing.controlHeight
                width: providerList.tabWidth
                selected: index === root.entryIndex
                hasCursor: root.cursorActive && index === root.entryIndex
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                verticalPadding: Style.spacing.controlPaddingY
                Accessible.name: Model.providerName(modelData)
                tooltipText: root.tabNames ? "" : Model.providerName(modelData)
                onClicked: {
                  root.cursorActive = true
                  root.selectEntry(index)
                }
                onHovered: function(isHovered) { if (isHovered) root.cursorActive = true }

                Row {
                  anchors.centerIn: parent
                  spacing: Style.spacing.controlGap

                  BrandMark {
                    visible: root.brandIcons
                    anchors.verticalCenter: parent.verticalCenter
                    width: providerList.markSize
                    height: providerList.markSize
                    brand: Model.brandIconFile(providerTab.modelData)
                    fallback: Model.providerIcon(providerTab.modelData)
                    foreground: root.brandTint(providerTab.modelData.brandColor, providerTab.tint)
                    fontFamily: root.fontFamily
                    fontSize: providerList.markSize
                  }

                  Text {
                    visible: root.tabNames
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, providerTab.width - Style.spacing.controlPaddingX * 2
                      - (root.brandIcons ? providerList.markSize + Style.spacing.controlGap : 0))
                    textFormat: Text.PlainText
                    text: Model.providerName(providerTab.modelData)
                    elide: Text.ElideRight
                    color: providerTab.tint
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: providerTab.selected
                  }
                }
              }
            }
          }

          Flow {
            id: cursorPoolToggles
            visible: !root.settingsOpen && !root.priorityOpen && (root.cursorEntry || root.antigravityEntry)
              && root.providerPoolButtons().length >= 2
            width: parent.width
            height: visible ? implicitHeight : 0
            flow: Flow.LeftToRight
            spacing: Style.spacing.md

            Repeater {
              model: root.providerPoolButtons()

              delegate: Button {
                required property var modelData

                height: Style.spacing.controlHeight
                width: implicitWidth
                text: modelData.label
                selected: root.providerPoolOn(modelData.poolId)
                enabled: root.providerPoolCanTurnOff(modelData.poolId) || !root.providerPoolOn(modelData.poolId)
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                verticalPadding: Style.spacing.controlPaddingY
                onClicked: root.toggleProviderPool(modelData.poolId)
              }
            }
          }

          NoticeCard {
            readonly property var current: root.statusNotice()
            visible: !root.settingsOpen && !root.priorityOpen && current !== null
            width: parent.width
            notice: current
            title: current ? root.tr("notice." + current.category) : ""
            copyText: root.tr("notice.copy")
            copiedText: root.tr("notice.copied")
            retryText: root.tr("notice.retry")
            foreground: root.foreground
            urgentColor: root.urgent
            fontFamily: root.fontFamily
            onCopyRequested: function(command) { root.copyToClipboard(command) }
            onRetryRequested: root.refresh()
          }

          BorderSurface {
            id: presetDriftBanner
            visible: !root.settingsOpen && !root.priorityOpen && root.presetDrifted
            width: parent.width
            implicitHeight: presetDriftCol.implicitHeight + Style.spacing.lg * 2
            color: root.alpha(Commons.Color.accent, 0.08)
            borderSpec: Border.flat(root.alpha(Commons.Color.accent, 0.45), 1)
            radius: Style.cornerRadius

            Column {
              id: presetDriftCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(12)
              anchors.rightMargin: Style.space(12)
              spacing: Style.space(8)

              Text {
                width: parent.width
                text: root.tr("preset.drifted_notice")
                textFormat: Text.PlainText
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              Flow {
                width: parent.width
                spacing: Style.space(8)

                Button {
                  text: root.tr("preset.apply")
                  iconText: "󰁯"
                  bordered: true
                  focusable: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  onClicked: root.applyBarPreset()
                }
                Button {
                  text: root.tr("preset.save")
                  iconText: "󰆓"
                  bordered: true
                  focusable: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  onClicked: root.saveBarPreset()
                }
              }
            }
          }

          Column {
            visible: !root.settingsOpen && !root.priorityOpen && root.loading && root.entries.length === 0
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              text: root.tr("section.usage")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Text {
              width: parent.width
              text: root.tr("loading.providers")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
            }
          }

          Column {
            id: usageSection
            visible: !root.settingsOpen && !root.priorityOpen
              && (root.displayedEntrySections.length > 0 || (root.antigravityEntry && (root.antigravityAccountTabs.length > 0 || root.antigravitySessionUnidentified)))
            width: parent.width
            spacing: Style.space(8)

            PanelSeparator {
              width: parent.width
              foreground: root.foreground
            }

            PanelSectionHeader {
              text: root.tr("section.usage_balance")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            BorderSurface {
              id: unidentifiedAccountCard
              visible: root.antigravityEntry && root.antigravitySessionUnidentified
              width: parent.width
              implicitHeight: unidentifiedCol.implicitHeight + Style.space(18)
              radius: Style.cornerRadius
              color: root.alpha(root.themeYellow, 0.10)
              borderSpec: Border.flat(root.alpha(root.themeYellow, 0.65), 1)

              Column {
                id: unidentifiedCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                spacing: Style.space(7)

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  BorderSurface {
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: Math.max(unidentifiedQText.implicitWidth + Style.space(8), Style.space(18))
                    implicitHeight: Style.space(18)
                    radius: height / 2
                    color: root.alpha(root.themeYellow, 0.22)
                    borderSpec: Border.flat(root.alpha(root.themeYellow, 0.75), 1)

                    Text {
                      id: unidentifiedQText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: "?"
                      color: root.themeYellow
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  Text {
                    width: Math.max(0, parent.width - Style.space(26))
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: "Conta atual não identificada"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    elide: Text.ElideRight
                  }
                }

                Text {
                  width: parent.width
                  textFormat: Text.PlainText
                  text: "Deseja adicionar a sessão atual ("
                    + AccountsHistory.shortAccountId(root.currentAntigravitySnapshot.cacheId)
                    + ") como nova conta?"
                    + (root.antigravityAccountTabs.length > 0 ? " Ou vincule a uma conta existente abaixo." : "")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                }

                Text {
                  visible: root.snapshotSummaryText() !== ""
                  width: parent.width
                  textFormat: Text.PlainText
                  text: "Uso detectado: " + root.snapshotSummaryText()
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }

                Row {
                  width: parent.width
                  spacing: Style.space(8)

                  Button {
                    height: Style.spacing.controlHeight - Style.space(2)
                    text: "Adicionar nova conta"
                    iconText: "󰐕"
                    bordered: true
                    selected: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    onClicked: root.openAddAccountModal()
                  }
                }
              }
            }

            Column {
              id: antigravityAccountTabRow
              visible: root.antigravityEntry && root.antigravityAccountTabs.length > 0
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: root.antigravityAccountTabs

                delegate: BorderSurface {
                  id: accountTabBtn
                  required property var modelData
                  readonly property bool isCurrentTab: root.activeAccountTab !== null && root.activeAccountTab.id === modelData.id
                  readonly property var typeInfo: modelData.accountTypeInfo || AccountsHistory.accountTypeInfo(modelData)
                  readonly property color badgeColor: root.accountTypeBadgeColor(typeInfo)
                  readonly property var checkStatus: AccountsHistory.accountCheckStatus(modelData, root.antigravityCheckThreshold, root.nowMs)
                  readonly property var dailyReset: AccountsHistory.dailyResetCountdown(modelData, root.nowMs)
                  readonly property var weeklyReset: AccountsHistory.weeklyResetCountdown(modelData, root.nowMs)
                  readonly property string weeklyBadgeText: checkStatus.checked
                    ? "󰄬 OK"
                    : (checkStatus.targetKind === "weekly"
                      ? checkStatus.countdownText
                      : (weeklyReset.visible ? weeklyReset.text : ""))
                  readonly property bool showWeeklyBadge: checkStatus.checked || weeklyBadgeText !== ""
                  readonly property string dailyResetTag: dailyReset.visible ? root.snapshotResetTag(dailyReset.resetAt) : ""
                  readonly property string weeklyResetTag: weeklyReset.visible && weeklyReset.text !== "agora" ? root.snapshotResetTag(weeklyReset.resetAt) : ""
                  readonly property string checkTooltip: checkStatus.checked
                    ? ("Verificado — soma " + checkStatus.combined + "% > " + checkStatus.threshold + "% e reset diário atingido"
                      + (weeklyReset.visible
                        ? (" · reset semanal" + (weeklyReset.text === "agora" ? " pendente" : " em " + weeklyReset.text + (weeklyResetTag !== "" ? " (" + weeklyResetTag + ")" : "")))
                        : ""))
                    : ("Soma " + checkStatus.combined + "% (limite > " + checkStatus.threshold + "%)"
                      + (dailyReset.visible ? (" · reset diário em " + dailyReset.text + (dailyResetTag !== "" ? " (" + dailyResetTag + ")" : "")) : "")
                      + (weeklyReset.visible
                        ? (" · reset semanal" + (weeklyReset.text === "agora" ? " pendente" : " em " + weeklyReset.text + (weeklyResetTag !== "" ? " (" + weeklyResetTag + ")" : "")))
                        : ""))
                  readonly property string tooltipText: AccountsHistory.displayLabel(modelData)
                    + " [" + typeInfo.label + "]"
                    + (modelData.isActive ? " (logada)" : " (deslogada)")
                    + "\nDiário: " + modelData.sessionAvailable + "% · Semanal: " + modelData.weeklyAvailable + "% · Soma: " + checkStatus.combined + "%"
                    + "\n" + checkTooltip
                  readonly property bool hot: accountCardMouse.containsMouse

                  width: antigravityAccountTabRow.width
                  implicitHeight: accountCardContent.implicitHeight + Style.space(16)
                  radius: Style.cornerRadius
                  color: accountCardMouse.pressed
                    ? Style.pressedFillFor(root.foreground, Commons.Color.accent)
                    : isCurrentTab
                      ? Style.selectedFillFor(root.foreground, Commons.Color.accent)
                      : hot
                        ? Style.hoverFillFor(root.foreground, Commons.Color.accent)
                        : root.alpha(root.foreground, 0.035)
                  borderSpec: Border.flat(
                    isCurrentTab
                      ? root.alpha(Commons.Color.accent, 0.75)
                      : hot
                        ? root.alpha(root.foreground, 0.35)
                        : root.alpha(root.foreground, 0.14),
                    1
                  )
                  Accessible.role: Accessible.Button
                  Accessible.name: AccountsHistory.displayLabel(modelData)
                    + " " + typeInfo.label
                    + " diário " + modelData.sessionAvailable + "%"
                    + " semanal " + modelData.weeklyAvailable + "%"
                    + (dailyReset.visible ? " reset diário em " + dailyReset.text : "")
                    + (checkStatus.checked ? " verificado" : (weeklyBadgeText !== "" ? " reset semanal em " + weeklyBadgeText : ""))

                  Behavior on color { ColorAnimation { duration: Style.duration(120) } }

                  ToolTip {
                    visible: accountTabBtn.tooltipText !== "" && accountCardMouse.containsMouse
                    text: accountTabBtn.tooltipText
                    delay: 400
                    padding: 0
                    background: BorderSurface {
                      color: Commons.Color.tooltip.background
                      borderSpec: Border.localOrSurfaceSpec("tooltip", "border", Commons.Color.tooltip.border, Commons.Color.tooltip.border, Math.max(1, Style.normalBorderWidth))
                      radius: 0
                    }
                    contentItem: Text {
                      textFormat: Text.PlainText
                      text: accountTabBtn.tooltipText
                      color: Commons.Color.tooltip.text
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      leftPadding: Style.spacing.controlPaddingX
                      rightPadding: Style.spacing.controlPaddingX
                      topPadding: Style.spacing.controlPaddingY
                      bottomPadding: Style.spacing.controlPaddingY
                    }
                  }

                  MouseArea {
                    id: accountCardMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selectAccountTab(accountTabBtn.modelData.id)
                  }

                  Column {
                    id: accountCardContent
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    spacing: Style.space(5)

                    Item {
                      width: parent.width
                      implicitHeight: Math.max(accountCardTitleRow.implicitHeight, accountCardBadgesRow.implicitHeight)

                      Row {
                        id: accountCardTitleRow
                        anchors.left: parent.left
                        anchors.right: accountCardBadgesRow.left
                        anchors.rightMargin: Style.space(8)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(5)

                        Rectangle {
                          visible: accountTabBtn.modelData.isActive
                          anchors.verticalCenter: parent.verticalCenter
                          width: Style.space(6)
                          height: Style.space(6)
                          radius: width / 2
                          color: root.themeGreen
                        }

                        Text {
                          width: Math.max(0, accountCardTitleRow.width - (accountTabBtn.modelData.isActive ? Style.space(11) : 0))
                          anchors.verticalCenter: parent.verticalCenter
                          textFormat: Text.PlainText
                          text: AccountsHistory.displayLabel(accountTabBtn.modelData)
                          color: accountTabBtn.isCurrentTab
                            ? Style.selectedStateColor(root.foreground, Commons.Color.accent)
                            : root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: accountTabBtn.isCurrentTab
                          elide: Text.ElideRight
                        }
                      }

                      Row {
                        id: accountCardBadgesRow
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(5)

                        BorderSurface {
                          anchors.verticalCenter: parent.verticalCenter
                          implicitWidth: accountTypeBadgeText.implicitWidth + Style.space(8)
                          implicitHeight: accountTypeBadgeText.implicitHeight + Style.space(3)
                          radius: Style.space(4)
                          color: accountTabBtn.typeInfo.isPaid
                            ? root.alpha(accountTabBtn.badgeColor, 0.22)
                            : root.alpha(root.foreground, 0.07)
                          borderSpec: Border.flat(
                            accountTabBtn.typeInfo.isPaid
                              ? root.alpha(accountTabBtn.badgeColor, 0.65)
                              : root.alpha(root.foreground, 0.22),
                            1
                          )

                          Text {
                            id: accountTypeBadgeText
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: accountTabBtn.typeInfo.label
                            color: accountTabBtn.badgeColor
                            font.family: root.fontFamily
                            font.pixelSize: Math.max(9, Style.font.caption - 1)
                            font.bold: accountTabBtn.typeInfo.isPaid
                          }
                        }

                        BorderSurface {
                          id: accountDailyResetBadge
                          visible: accountTabBtn.dailyReset.visible
                          anchors.verticalCenter: parent.verticalCenter
                          implicitWidth: accountDailyResetText.implicitWidth + Style.space(8)
                          implicitHeight: accountDailyResetText.implicitHeight + Style.space(3)
                          radius: Style.space(4)
                          color: root.alpha(root.foreground, 0.07)
                          borderSpec: Border.flat(root.alpha(root.foreground, 0.22), 1)

                          Text {
                            id: accountDailyResetText
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: "󰔟 " + accountTabBtn.dailyReset.text
                            color: root.dim
                            font.family: root.fontFamily
                            font.pixelSize: Math.max(9, Style.font.caption - 1)
                          }
                        }

                        BorderSurface {
                          visible: accountTabBtn.showWeeklyBadge
                          anchors.verticalCenter: parent.verticalCenter
                          implicitWidth: accountCheckBadgeText.implicitWidth + Style.space(8)
                          implicitHeight: accountCheckBadgeText.implicitHeight + Style.space(3)
                          radius: Style.space(4)
                          color: accountTabBtn.checkStatus.checked
                            ? root.alpha(root.themeGreen, 0.22)
                            : root.alpha(root.foreground, 0.07)
                          borderSpec: Border.flat(
                            accountTabBtn.checkStatus.checked
                              ? root.alpha(root.themeGreen, 0.65)
                              : root.alpha(root.foreground, 0.22),
                            1
                          )

                          Text {
                            id: accountCheckBadgeText
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: accountTabBtn.checkStatus.checked
                              ? "󰄬 OK"
                              : ("󰃭 " + accountTabBtn.weeklyBadgeText)
                            color: accountTabBtn.checkStatus.checked ? root.themeGreen : root.dim
                            font.family: root.fontFamily
                            font.pixelSize: Math.max(9, Style.font.caption - 1)
                            font.bold: accountTabBtn.checkStatus.checked
                          }
                        }
                      }
                    }

                    Item {
                      width: parent.width
                      implicitHeight: Math.max(accountCardMetricsText.implicitHeight, accountLinkActionBtn.visible ? Math.max(accountLinkActionBtn.implicitHeight, accountLinkActionBtn.height) : 0)

                      Text {
                        id: accountCardMetricsText
                        anchors.left: parent.left
                        anchors.right: accountLinkActionBtn.visible ? accountLinkActionBtn.left : parent.right
                        anchors.rightMargin: accountLinkActionBtn.visible ? Style.space(6) : 0
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: "Diário " + accountTabBtn.modelData.sessionAvailable + "% · Semanal " + accountTabBtn.modelData.weeklyAvailable + "%"
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }

                      Button {
                        id: accountLinkActionBtn
                        visible: root.antigravityHasCache
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        height: Style.spacing.controlHeight - Style.space(6)
                        text: accountTabBtn.modelData.isActive ? "ON" : "OFF"
                        tooltipText: accountTabBtn.modelData.isActive
                          ? "Vinculada à sessão atual. Clique para desvincular e restaurar os dados anteriores."
                          : "Não vinculada. Clique para vincular à sessão atual do Antigravity."
                        Accessible.name: accountTabBtn.modelData.isActive
                          ? "Vinculada à conta atual (ON)"
                          : "Não vinculada à conta atual (OFF)"
                        bordered: true
                        selected: accountTabBtn.modelData.isActive
                        accent: accountTabBtn.modelData.isActive ? root.themeGreen : Commons.Color.accent
                        foreground: accountTabBtn.modelData.isActive ? root.themeGreen : root.dim
                        fontFamily: root.fontFamily
                        fontSize: Math.max(9, Style.font.caption - 1)
                        verticalPadding: Style.space(1)
                        onClicked: {
                          if (accountTabBtn.modelData.isActive) root.openUnlinkAccountModal(accountTabBtn.modelData.id)
                          else root.openLinkAccountModal(accountTabBtn.modelData.id)
                        }
                      }
                    }
                  }
                }
              }
            }

            Column {
              id: antigravityAccountHeader
              visible: root.antigravityEntry && root.activeAccountTab !== null
              width: parent.width
              spacing: Style.space(6)

              Column {
                visible: !root.editingAccountLabel
                width: parent.width
                spacing: Style.space(6)

                Text {
                  width: parent.width
                  text: root.activeAccountTab
                    ? ("Conta: " + AccountsHistory.displayLabel(root.activeAccountTab)
                      + (root.activeAccountTab.isActive ? " (atual)" : " (deslogada)"))
                    : ""
                  textFormat: Text.PlainText
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  elide: Text.ElideMiddle
                }

                Flow {
                  id: accountActionsRow
                  width: parent.width
                  flow: Flow.LeftToRight
                  spacing: Style.space(6)

                  Button {
                    height: Style.spacing.controlHeight - Style.space(4)
                    text: root.activeAccountTab
                      ? (root.activeAccountTab.accountTypeInfo || AccountsHistory.accountTypeInfo(root.activeAccountTab)).label
                      : "Free"
                    tooltipText: "Clique para alternar o tipo da conta (Free / Pro / Ultra / Jio)."
                    bordered: true
                    foreground: root.activeAccountTab
                      ? root.accountTypeBadgeColor(root.activeAccountTab.accountTypeInfo || AccountsHistory.accountTypeInfo(root.activeAccountTab))
                      : root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    verticalPadding: Style.space(2)
                    onClicked: if (root.activeAccountTab) root.cycleAccountType(root.activeAccountTab.id)
                  }

                  Button {
                    height: Style.spacing.controlHeight - Style.space(4)
                    text: "Renomear"
                    tooltipText: root.activeAccountTab
                      ? ("Altera apenas o nome exibido; o ID fixo (" + AccountsHistory.shortAccountId(root.activeAccountTab.id) + ") é preservado.")
                      : "Altera apenas o nome exibido."
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    verticalPadding: Style.space(2)
                    onClicked: root.startRenameAccount()
                  }

                  Button {
                    visible: root.activeAccountTab !== null && !root.activeAccountTab.isActive
                    height: Style.spacing.controlHeight - Style.space(4)
                    text: "Resetar limite"
                    tooltipText: "Zera localmente os percentuais salvos desta conta (100% disponível) até o próximo login."
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    verticalPadding: Style.space(2)
                    onClicked: if (root.activeAccountTab) root.resetInactiveAccount(root.activeAccountTab.id)
                  }

                  Button {
                    visible: root.activeAccountTab !== null
                      && root.pendingDeleteAccountId !== root.activeAccountTab.id
                    height: Style.spacing.controlHeight - Style.space(4)
                    text: "Excluir"
                    tooltipText: root.activeAccountTab && root.activeAccountTab.isActive
                      ? "Remove esta aba do histórico local. Se continuar logada no Antigravity, ela voltará na próxima atualização."
                      : "Remove esta aba do histórico local."
                    bordered: true
                    foreground: root.urgent
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    verticalPadding: Style.space(2)
                    onClicked: if (root.activeAccountTab) root.requestDeleteAccount(root.activeAccountTab.id)
                  }

                  Button {
                    visible: root.activeAccountTab !== null
                      && root.pendingDeleteAccountId === root.activeAccountTab.id
                    height: Style.spacing.controlHeight - Style.space(4)
                    text: "Confirmar exclusão"
                    bordered: true
                    selected: true
                    foreground: root.urgent
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    verticalPadding: Style.space(2)
                    onClicked: if (root.activeAccountTab) root.confirmDeleteAccount(root.activeAccountTab.id)
                  }

                  Button {
                    visible: root.activeAccountTab !== null
                      && root.pendingDeleteAccountId === root.activeAccountTab.id
                    height: Style.spacing.controlHeight - Style.space(4)
                    text: "Cancelar"
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    verticalPadding: Style.space(2)
                    onClicked: root.cancelDeleteAccount()
                  }
                }
              }

              Column {
                visible: root.editingAccountLabel
                width: parent.width
                spacing: Style.space(4)

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  TextField {
                    id: accountLabelField
                    width: Math.max(0, parent.width - saveLabelBtn.width - cancelLabelBtn.width - parent.spacing * 2)
                    height: Style.spacing.controlHeight
                    text: root.editingAccountDraft
                    placeholderText: "E-mail ou nome da conta"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    onTextChanged: root.editingAccountDraft = text
                    onAccepted: root.commitRenameAccount()
                    Keys.onEscapePressed: root.cancelRenameAccount()
                  }

                  Button {
                    id: saveLabelBtn
                    height: Style.spacing.controlHeight
                    text: "Salvar"
                    bordered: true
                    selected: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    onClicked: root.commitRenameAccount()
                  }

                  Button {
                    id: cancelLabelBtn
                    height: Style.spacing.controlHeight
                    text: "Cancelar"
                    bordered: true
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    onClicked: root.cancelRenameAccount()
                  }
                }

                Text {
                  width: parent.width
                  text: "ID fixo: "
                    + AccountsHistory.shortAccountId(root.editingAccountTargetId !== ""
                      ? root.editingAccountTargetId
                      : (root.activeAccountTab ? root.activeAccountTab.id : ""))
                    + " (não é alterado ao renomear)"
                  textFormat: Text.PlainText
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }
            }

            Repeater {
              model: root.displayedEntrySections

              Column {
                required property var modelData
                width: usageSection.width

                // `visible` alone is not enough: QML evaluates the bindings of
                // hidden items too, so every row used to be handed to all three
                // components and the two that did not match read fields the row
                // does not carry. A "spacer" row has no label or value, which is
                // what produced the TypeError below on every report.
                MetricRow {
                  visible: modelData.type === "metric"
                  width: parent.width
                  row: modelData.type === "metric" ? modelData : null
                }

                DetailRow {
                  visible: modelData.type === "text"
                  width: parent.width
                  row: modelData.type === "text" ? modelData : null
                }

                BlockRow {
                  visible: modelData.type === "block"
                  width: parent.width
                  row: modelData.type === "block" ? modelData : null
                }

                Item {
                  visible: modelData.type === "spacer"
                  width: 1
                  height: Style.space(4)
                }
              }
            }
          }

          Text {
            visible: !root.settingsOpen && !root.priorityOpen && !root.loading && !root.entry && root.statusMessage() === ""
            width: parent.width
            topPadding: Style.space(20)
            text: root.tr("empty.no_usage")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
          }

          Text {
            visible: !root.settingsOpen && !root.priorityOpen && root.entryFetchedAt !== ""
            width: parent.width
            topPadding: Style.space(2)
            text: I18n.formatUpdated(root.entryFetchedAt, root.nowMs, root.uiLocale)
              + (usageProcess.running ? " · refreshing…" : "")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
          }
        }
      }
      }

      // Captura cliques fora do modal sem véu escurecido (o fundo usa MultiEffect blur).
      MouseArea {
        visible: root.accountModalMode !== ""
        anchors.fill: parent
        onClicked: root.closeAccountModal()
      }

      BorderSurface {
        id: accountConfirmModal
        readonly property var targetRec: root.accountModalTargetRecord()
        readonly property var activeRec: root.accountModalActiveRecord()
        readonly property string targetName: targetRec ? AccountsHistory.displayLabel(targetRec) : ""
        readonly property string activeName: activeRec ? AccountsHistory.displayLabel(activeRec) : ""
        readonly property string cacheShortId: AccountsHistory.shortAccountId(root.currentAntigravitySnapshot.cacheId)
        readonly property var backupInfo: root.accountHistoryState ? root.accountHistoryState.activeLinkBackup : null

        visible: root.accountModalMode !== ""
        focus: root.accountModalMode !== ""
        anchors.centerIn: parent
        width: parent.width - Style.space(16)
        implicitHeight: modalBodyCol.implicitHeight + Style.space(24)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.popups.background.r, Commons.Color.popups.background.g, Commons.Color.popups.background.b, 0.94)
        borderSpec: Border.flat(root.alpha(Commons.Color.accent, 0.8), Math.max(1, Style.normalBorderWidth))
        opacity: root.accountModalMode !== "" ? 1 : 0
        scale: root.accountModalMode !== "" ? 1 : 0.97

        Behavior on opacity {
          NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
        }
        Behavior on scale {
          NumberAnimation { duration: Style.duration(160); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
        }

        Keys.onEscapePressed: root.closeAccountModal()

        // Impede que cliques dentro do modal o fechem.
        MouseArea {
          anchors.fill: parent
          onClicked: {}
        }

        Column {
          id: modalBodyCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(10)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.accountModalMode === "add"
              ? "Adicionar nova conta"
              : (root.accountModalMode === "link" ? "Vincular à conta atual" : "Desvincular conta atual")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            font.bold: true
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            text: {
              if (root.accountModalMode === "add") {
                return "Confirmar adição da sessão atual (" + accountConfirmModal.cacheShortId + ") como uma nova conta?"
              }
              if (root.accountModalMode === "link") {
                var msg = "Confirmar vinculação da sessão atual (" + accountConfirmModal.cacheShortId + ") à conta \"" + accountConfirmModal.targetName + "\"?"
                if (accountConfirmModal.activeRec && accountConfirmModal.targetRec && accountConfirmModal.activeRec.id !== accountConfirmModal.targetRec.id) {
                  msg += "\n\nA conta \"" + accountConfirmModal.activeName + "\" voltará aos seus dados anteriores."
                }
                return msg
              }
              if (root.accountModalMode === "unlink") {
                var umsg = "Desvincular a sessão atual (" + accountConfirmModal.cacheShortId + ") da conta \"" + accountConfirmModal.targetName + "\"?"
                if (accountConfirmModal.backupInfo && accountConfirmModal.backupInfo.wasCreated) {
                  umsg += "\n\nComo esta conta foi criada pela sessão atual, ela será removida da lista e a sessão voltará a ficar não identificada."
                } else {
                  umsg += "\n\nA conta voltará aos seus dados anteriores e a sessão atual ficará não identificada."
                }
                return umsg
              }
              return ""
            }
          }

          Text {
            visible: root.snapshotSummaryText() !== "" && (root.accountModalMode === "add" || root.accountModalMode === "link")
            width: parent.width
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            text: "Sessão atual: " + root.snapshotSummaryText()
          }

          TextField {
            id: accountModalNameField
            visible: root.accountModalMode === "add"
            width: parent.width
            height: Style.spacing.controlHeight
            text: root.accountModalLabelDraft
            placeholderText: "Nome ou e-mail da conta (opcional)"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            onTextChanged: root.accountModalLabelDraft = text
            onAccepted: root.confirmAccountModal()
            Keys.onEscapePressed: root.closeAccountModal()
          }

          Row {
            anchors.right: parent.right
            spacing: Style.space(8)

            Button {
              height: Style.spacing.controlHeight
              text: "Cancelar"
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.closeAccountModal()
            }

            Button {
              height: Style.spacing.controlHeight
              enabled: root.accountModalMode === "unlink" || (!usageProcess.running && !root.antigravityCachePendingReload)
              text: (root.accountModalMode !== "unlink" && (usageProcess.running || root.antigravityCachePendingReload))
                ? "Atualizando…"
                : (root.accountModalMode === "link"
                  ? "Confirmar vinculação"
                  : (root.accountModalMode === "unlink" ? "Desvincular" : "Confirmar"))
              bordered: true
              selected: true
              foreground: root.accountModalMode === "unlink" ? root.urgent : root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.confirmAccountModal()
            }
          }
        }
      }
    }
  }

  component MetricRow: Column {
    id: metricRow
    property var row: null
    // A grouped metric is a sub-row (SuperGrok's product slices under
    // "Breakdown"): dim label, thin muted gauge, no RAG colouring — the
    // overall meter above stays the binding constraint. The indent is applied
    // as margins inside full-width children, never as positioner padding: a
    // Column's leftPadding shifts children without narrowing them, which
    // pushes right-anchored values past the panel edge.
    readonly property bool grouped: row ? String(row.group || "") !== "" : false
    readonly property string severity: !grouped && row ? String(row.severity || "") : ""
    readonly property color ragColor: root.severityColorOf(metricRow.severity)
    readonly property color labelColor: grouped ? root.dim : root.foreground
    readonly property color valueColor: grouped ? metricRow.labelColor : metricRow.ragColor
    readonly property color fillColor: grouped
      ? root.alpha(root.foreground, 0.38)
      : metricRow.ragColor
    readonly property int indent: grouped ? Style.space(10) : 0
    readonly property string detailText: I18n.displayDetail(root.uiLocale, Model.metricDetail(row))
    readonly property string resetText: row ? I18n.formatReset(row.reset_at, root.nowMs, root.uiLocale, row.regen) : ""
    readonly property int shownPercent: row ? Model.shownPercent(row.percent, Model.metricShowAs(row, root.showAs)) : 0
    readonly property var valueView: Model.metricValueView(row, root.showAs)
    readonly property string valueText: valueView.left
      ? I18n.t(root.uiLocale, "metric.left", { percent: valueView.percent })
      : valueView.text
    readonly property var valueParts: Model.valueParts(valueText)

    spacing: Style.space(grouped ? 4 : 6)

    Item {
      width: parent.width
      implicitHeight: Math.max(metricLabel.implicitHeight, metricValue.implicitHeight)

      Text {
        id: metricLabel
        text: metricRow.row ? I18n.displayLabel(root.uiLocale, metricRow.row.label) : ""
        textFormat: Text.PlainText
        color: metricRow.labelColor
        font.family: root.fontFamily
        font.pixelSize: metricRow.grouped ? Style.font.caption : Style.font.body
        elide: Text.ElideRight
        anchors.left: parent.left
        anchors.leftMargin: metricRow.indent
        anchors.right: metricValue.left
        anchors.rightMargin: Style.spacing.sm
        anchors.baseline: metricValue.baseline
      }

      // The figure leads; the % sits tight beside it on the same baseline as
      // the label, and words such as "left" stay secondary.
      Row {
        id: metricValue
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0
        // Anchors only reach siblings, so the row publishes its figure's
        // baseline for the label beside it.
        baselineOffset: valueFigure.y + valueFigure.baselineOffset
        Accessible.name: metricRow.valueText

        Text {
          visible: text !== ""
          anchors.baseline: valueFigure.baseline
          rightPadding: Style.space(3)
          text: metricRow.valueParts.prefix
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
        Text {
          id: valueFigure
          text: metricRow.valueParts.figure
          textFormat: Text.PlainText
          color: metricRow.valueColor
          font.family: root.fontFamily
          font.pixelSize: metricRow.grouped ? Style.font.bodySmall : Style.font.title
          font.bold: !metricRow.grouped
        }
        Text {
          visible: text !== ""
          anchors.baseline: valueFigure.baseline
          text: metricRow.valueParts.unit
          textFormat: Text.PlainText
          color: metricRow.valueColor
          opacity: 0.6
          font.family: root.fontFamily
          font.pixelSize: valueFigure.font.pixelSize
        }
        Text {
          visible: text !== ""
          anchors.baseline: valueFigure.baseline
          text: metricRow.valueParts.suffix
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }

    Item {
      width: parent.width
      implicitHeight: Math.max(Style.space(4), Math.round(Style.spacing.controlHeight * (metricRow.grouped ? 0.10 : 0.14)))

      Rectangle {
        id: meterTrack
        anchors.fill: parent
        anchors.leftMargin: metricRow.indent
        radius: height / 2
        color: metricRow.grouped ? root.alpha(root.foreground, 0.10) : root.track
      }

      Rectangle {
        anchors.left: meterTrack.left
        anchors.verticalCenter: meterTrack.verticalCenter
        height: meterTrack.height
        radius: meterTrack.radius
        width: meterTrack.width * root.clamp(metricRow.shownPercent / 100, 0, 1)
        color: metricRow.fillColor

        Behavior on width {
          NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }
      }

      Rectangle {
        id: paceMarker
        readonly property var markerPercent: root.paceMarker
          ? Model.paceMarkerPercent(metricRow.row, root.nowMs, root.showAs)
          : null
        visible: markerPercent !== null
        width: Math.max(2, Math.round(meterTrack.height / 2))
        height: meterTrack.height + Style.space(6)
        radius: width / 2
        anchors.verticalCenter: meterTrack.verticalCenter
        x: meterTrack.x + root.clamp(meterTrack.width * (markerPercent || 0) / 100 - width / 2, 0, meterTrack.width - width)
        color: root.foreground
        opacity: 0.85
      }
    }

    Text {
      visible: text !== ""
      width: parent.width
      leftPadding: metricRow.indent
      text: metricRow.detailText
      textFormat: Text.PlainText
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      wrapMode: Text.WordWrap
    }

    Text {
      visible: text !== ""
      width: parent.width
      leftPadding: metricRow.indent
      text: metricRow.resetText
      textFormat: Text.PlainText
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      // The row now carries a date and clock as well as the countdown, so it
      // can outgrow a narrow panel. Wrap like the detail line above it rather
      // than painting past the panel edge.
      wrapMode: Text.WordWrap
    }
  }

  component DetailRow: Item {
    id: detailRow
    property var row: null
    readonly property bool heading: row && row.label !== "" && row.value === ""

    implicitHeight: heading ? headingLabel.implicitHeight : Math.max(detailLabel.implicitHeight, detailValue.implicitHeight)

    PanelSectionHeader {
      id: headingLabel
      visible: detailRow.heading
      width: parent.width
      text: detailRow.row ? Model.autoTextSafe(String(detailRow.row.label || "").toUpperCase()) : ""
      foreground: root.foreground
      fontFamily: root.fontFamily
    }

    Text {
      id: detailLabel
      visible: !detailRow.heading && text !== ""
      text: detailRow.row ? I18n.displayLabel(root.uiLocale, detailRow.row.label) : ""
      textFormat: Text.PlainText
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: true
      anchors.left: parent.left
      anchors.top: parent.top
      width: Math.min(implicitWidth, parent.width * 0.42)
      elide: Text.ElideRight
    }

    Text {
      id: detailValue
      visible: !detailRow.heading
      text: detailRow.row ? detailRow.row.value : ""
      textFormat: Text.PlainText
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      horizontalAlignment: detailLabel.visible ? Text.AlignRight : Text.AlignLeft
      wrapMode: Text.WordWrap
      anchors.left: detailLabel.visible ? detailLabel.right : parent.left
      anchors.leftMargin: detailLabel.visible ? Style.spacing.md : 0
      anchors.right: parent.right
      anchors.top: parent.top
    }
  }

  component BlockRow: Column {
    id: blockRow
    property var row: null

    spacing: Style.space(4)

    Text {
      width: parent.width
      text: blockRow.row ? blockRow.row.label : ""
      textFormat: Text.PlainText
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: true
      elide: Text.ElideRight
    }

    Text {
      width: parent.width
      text: blockRow.row && blockRow.row.body ? blockRow.row.body.join("\n") : ""
      textFormat: Text.PlainText
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      wrapMode: Text.WordWrap
    }
  }
}
