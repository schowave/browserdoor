<script lang="ts">
  import { onMount, tick } from "svelte";
  import { settings, type RuleResult, type RuleView, type SettingsView, type TargetRowView } from "../lib/api";
  import { t } from "../lib/i18n";
  import TargetIcon from "../lib/TargetIcon.svelte";

  type Tab = "general" | "targets" | "rules" | "advanced";

  let view = $state<SettingsView | null>(null);
  const tabs: Tab[] = ["general", "targets", "rules", "advanced"];
  const fromHash = location.hash.slice(1) as Tab;
  let tab = $state<Tab>(tabs.includes(fromHash) ? fromHash : "general");
  let recording = $state<string | null>(null);
  let renaming = $state<string | null>(null);
  let renameText = $state("");
  let notice = $state<string | null>(null);
  let noticeTimer: number | undefined;
  let menu = $state<{ row: TargetRowView; x: number; y: number } | null>(null);
  let dragFrom = $state<number | null>(null);
  let dropAt = $state<number | null>(null);
  // The Rules pane's new rule: + opens its form below the list; the app (null for any) and the host
  // being typed become a rule only on Add or Enter.
  let adding = $state(false);
  let draftHostInput = $state<HTMLInputElement | null>(null);
  /** Whether `ruleError` is about the new rule, so the form clears only its own note. */
  let draftRefused = false;
  let draftApp = $state<string | null>(null);
  let draftHost = $state("");
  let draftTarget = $state<string | null>(null);
  /** Why the last rule edit was refused; null once one succeeds. */
  let ruleError = $state<string | null>(null);
  /** The value of the app menus' last item, which asks for a program instead of naming one. */
  const CHOOSE = "\u0000choose";
  const newTarget = $derived(
    draftTarget !== null && view?.rows.some((r) => r.id === draftTarget) ? draftTarget : (view?.rows[0]?.id ?? null),
  );

  async function run(p: Promise<SettingsView>) {
    try {
      view = await p;
    } catch (e) {
      console.error(e);
    }
  }

  function showNotice(text: string) {
    notice = text;
    clearTimeout(noticeTimer);
    noticeTimer = window.setTimeout(() => (notice = null), 4000);
  }

  // The key field is a recorder: click it, press a key. Esc cancels, Delete or Backspace removes
  // the custom key (SPEC 6.3).
  function onRecorderKey(e: KeyboardEvent, row: TargetRowView) {
    e.preventDefault();
    e.stopPropagation();
    if (e.key === "Escape") {
      recording = null;
      return;
    }
    if (e.key === "Delete" || e.key === "Backspace") {
      recording = null;
      settings.setHotkey(row.id, "").then((r) => (view = r.view));
      return;
    }
    if (e.key.length !== 1 || e.ctrlKey || e.metaKey || (e.altKey && !e.ctrlKey) || e.key === " ") return;
    recording = null;
    settings.setHotkey(row.id, e.key).then((r) => {
      view = r.view;
      if (r.previous) showNotice(t("{key} moved here from {name}.", { key: e.key.toUpperCase(), name: r.previous }));
    });
  }

  async function startRename(row: TargetRowView) {
    renaming = row.id;
    renameText = row.displayName;
    await tick();
    document.querySelector<HTMLInputElement>("input.rename")?.select();
  }

  function commitRename(row: TargetRowView) {
    if (renaming !== row.id) return;
    renaming = null;
    if (renameText !== row.displayName) run(settings.rename(row.id, renameText.trim()));
  }

  function onDrop(to: number) {
    if (dragFrom !== null && view) {
      const target = to > dragFrom ? to - 1 : to;
      if (target !== dragFrom) run(settings.moveRow(dragFrom, target));
    }
    dragFrom = null;
    dropAt = null;
  }

  function onRowKey(e: KeyboardEvent, index: number) {
    if (!view) return;
    if (e.altKey && (e.key === "ArrowUp" || e.key === "ArrowDown")) {
      e.preventDefault();
      const to = e.key === "ArrowUp" ? index - 1 : index + 1;
      if (to >= 0 && to < view.rows.length) run(settings.moveRow(index, to));
    }
  }

  // Rules (SPEC 4.1). Every part of a rule can be changed in its row: the app in its menu, the
  // host in its field (Enter or leaving the field applies it), the target in its menu.

  function refusal(app: string | null, host: string): string {
    return !host.trim() && app === null
      ? t("A rule needs an app, a host or both.")
      : t("“{input}” isn't a host name. Enter one like vpn.example.com, without * or an IP address.", {
          input: host.trim(),
        });
  }

  /** Applies a rule edit; false if it was refused (then `ruleError` says why) or failed. */
  async function applyRule(p: Promise<RuleResult>, app: string | null, host: string): Promise<boolean> {
    try {
      const r = await p;
      view = r.view;
      ruleError = r.index === null ? refusal(app, host) : null;
      return r.index !== null;
    } catch (e) {
      console.error(e);
      return false;
    }
  }

  async function openNewRule() {
    adding = true;
    await tick();
    draftHostInput?.focus();
  }

  function clearDraftNote() {
    if (draftRefused) ruleError = null;
    draftRefused = false;
  }

  /** Closes the new rule's form and forgets what was in it. */
  function closeNewRule() {
    adding = false;
    draftApp = null;
    draftHost = "";
    draftTarget = null;
    clearDraftNote();
  }

  async function addRule() {
    if (newTarget === null) return;
    const added = await applyRule(settings.setRule(draftApp, draftHost, newTarget), draftApp, draftHost);
    draftRefused = !added && ruleError !== null;
    if (added) closeNewRule();
  }

  /** The app menu's value for `app`: the offered App ID that equals it ignoring case, as rules match
   * them; "" for any app. */
  function appChoice(app: string | null): string {
    if (app === null) return "";
    const lower = app.toLowerCase();
    return view?.ruleApps.find((a) => a.id.toLowerCase() === lower)?.id ?? app;
  }

  /** What an app menu now names: an app, null for any app, undefined if "Choose Program…" was cancelled. */
  async function chosenApp(select: HTMLSelectElement): Promise<string | null | undefined> {
    if (select.value !== CHOOSE) return select.value === "" ? null : select.value;
    try {
      const r = await settings.pickRuleApp();
      view = r.view;
      if (r.app !== null) return r.app;
    } catch (e) {
      console.error(e);
    }
    return undefined;
  }

  /** Shows `app` in the menu once the page has its options. Svelte doesn't write a value that didn't
   * change back to the menu, so after "Choose Program…" picked the app it already named, the menu
   * would stay on "Choose Program…". */
  async function show(select: HTMLSelectElement, app: string | null) {
    await tick();
    select.value = appChoice(app);
  }

  async function setDraftApp(select: HTMLSelectElement) {
    const app = await chosenApp(select);
    if (app !== undefined) draftApp = app;
    await show(select, draftApp);
  }

  /** The host in `rule`'s row as typed, which may not be applied yet. */
  function typedHost(el: HTMLElement, rule: RuleView): string {
    const input = el.closest(".rule")?.querySelector<HTMLInputElement>("input.host");
    return input?.value.trim() ?? rule.host ?? "";
  }

  async function setRuleApp(select: HTMLSelectElement, rule: RuleView) {
    const app = await chosenApp(select);
    const host = typedHost(select, rule);
    const applied = app !== undefined && (await applyRule(settings.editRule(rule.index, app, host), app, host));
    await show(select, applied ? app : rule.app);
  }

  function hostHelp(rule: RuleView): string {
    if (rule.canMatch) return rule.host ?? t("Links to any host");
    // An app can't help a host that isn't one (`*.example.com`): the host has to change.
    return rule.host === null
      ? t("This rule matches no link. Enter a host like vpn.example.com, or choose an app.")
      : t("This rule matches no link: “{input}” isn't a host name. Enter one like vpn.example.com.", {
          input: rule.host,
        });
  }

  async function setRuleHost(input: HTMLInputElement, rule: RuleView) {
    const host = input.value.trim();
    if (host === (rule.host ?? "")) return;
    if (!(await applyRule(settings.editRule(rule.index, rule.app, host), rule.app, host))) input.value = rule.host ?? "";
  }

  // A rule's target menu goes back to its target if the call failed.
  async function setRuleTarget(select: HTMLSelectElement, rule: RuleView) {
    try {
      view = await settings.setRuleTarget(rule.index, select.value);
    } catch (e) {
      console.error(e);
      select.value = rule.target;
    }
  }

  function updateLine(v: SettingsView): string {
    switch (v.update.kind) {
      case "checking":
        return t("Checking…");
      case "upToDate":
        return t("Browserdoor {v} is up to date.", { v: v.version });
      case "available":
        return t("Browserdoor {v} is available.", { v: v.update.version });
      case "failed":
        return v.update.message;
      default:
        return t("Version {v}", { v: v.version });
    }
  }

  onMount(() => {
    settings.state().then((v) => (view = v));
    const offs = [
      settings.onChanged(() => settings.state().then((v) => (view = v))),
      settings.onShowTab((name) => (tab = name as Tab)),
    ];
    const closeMenu = () => (menu = null);
    window.addEventListener("click", closeMenu);
    window.addEventListener("blur", closeMenu);
    const noBrowserMenu = (e: Event) => e.preventDefault();
    window.addEventListener("contextmenu", noBrowserMenu);
    return () => {
      offs.forEach((o) => o.then((f) => f()));
      window.removeEventListener("click", closeMenu);
      window.removeEventListener("blur", closeMenu);
      window.removeEventListener("contextmenu", noBrowserMenu);
    };
  });
</script>

{#if view}
  <div class="window" style:--accent={view.accent}>
    <div class="tabs" role="tablist" aria-label="Browserdoor">
      {#each [["general", t("General")], ["targets", t("Targets")], ["rules", t("Rules")], ["advanced", t("Advanced")]] as [id, label] (id)}
        <button
          role="tab"
          class={["subtle tab", { active: tab === id }]}
          aria-selected={tab === id}
          onclick={() => (tab = id as Tab)}>{label}</button
        >
      {/each}
    </div>

    {#if tab === "general"}
      <section class="pane">
        <div class="card">
          <div class="text">
            <h2>{t("Default browser")}</h2>
            <p>
              {view.isDefaultBrowser
                ? t("Browserdoor is your default browser.")
                : t("Browserdoor is not your default browser.")}
            </p>
            {#if !view.isDefaultBrowser}
              <p class="secondary">{t("Windows asks you to choose Browserdoor in Settings › Apps › Default apps.")}</p>
            {/if}
          </div>
          {#if !view.isDefaultBrowser}
            <button class="accent" onclick={() => settings.makeDefault()}>{t("Make Default Browser…")}</button>
          {/if}
        </div>

        <label class="card">
          <div class="text">
            <h2>{t("Start at login")}</h2>
            {#if view.autostartError}<p class="error">{view.autostartError}</p>{/if}
          </div>
          <input
            type="checkbox"
            class="toggle"
            checked={view.autostart}
            onchange={(e) => run(settings.setAutostart(e.currentTarget.checked))}
          />
        </label>

        <label class="card">
          <div class="text">
            <h2>{t("Show in notification area")}</h2>
            <p class="secondary">{t("Without the icon, start Browserdoor again to open the settings.")}</p>
          </div>
          <input
            type="checkbox"
            class="toggle"
            checked={view.showInTray}
            onchange={(e) => run(settings.setShowInTray(e.currentTarget.checked))}
          />
        </label>

        <div class="card column">
          <div class="row">
            <div class="text">
              <h2>{t("Updates")}</h2>
              <p class={{ error: view.update.kind === "failed" }}>{updateLine(view)}</p>
            </div>
            {#if view.update.kind === "available"}
              <button class="accent" onclick={() => settings.update()}>{t("Update…")}</button>
            {:else}
              <button disabled={view.update.kind === "checking"} onclick={() => run(settings.checkForUpdates())}>
                {t("Check Now")}
              </button>
            {/if}
          </div>
          <label class="row inner">
            <span>{t("Check for updates automatically")}</span>
            <input
              type="checkbox"
              class="toggle"
              checked={view.checkAutomatically}
              onchange={(e) => run(settings.setCheckAutomatically(e.currentTarget.checked))}
            />
          </label>
        </div>
      </section>
    {:else if tab === "targets"}
      <section class="pane targets">
        {#if view.zenOverride}
          <div class="card warning" role="alert">
            <span>{t("Zen sends links from other apps to its own default route, not to the space you pick.")}</span>
            <button onclick={() => run(settings.removeZenOverride())}>{t("Use the Space I Pick…")}</button>
          </div>
        {/if}
        <div class="list" role="list">
          {#each view.rows as row, i (row.id)}
            <!-- Sorting by keyboard: Alt+↑/↓ (onRowKey). -->
            <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
            <div
              role="listitem"
              class={[
                "target",
                {
                  hidden: row.hidden,
                  "drop-before": dropAt === i && dragFrom !== null && dragFrom !== i && dragFrom !== i - 1,
                },
              ]}
              draggable={recording === null && renaming === null}
              ondragstart={(e) => {
                dragFrom = i;
                e.dataTransfer?.setData("text/plain", row.id);
              }}
              ondragover={(e) => {
                e.preventDefault();
                const r = e.currentTarget.getBoundingClientRect();
                dropAt = e.clientY < r.top + r.height / 2 ? i : i + 1;
              }}
              ondrop={(e) => {
                e.preventDefault();
                onDrop(dropAt ?? i);
              }}
              ondragend={() => {
                dragFrom = null;
                dropAt = null;
              }}
              oncontextmenu={(e) => {
                e.preventDefault();
                menu = { row, x: e.clientX, y: e.clientY };
              }}
              onkeydown={(e) => onRowKey(e, i)}
            >
              <span class="handle" aria-hidden="true">⋮⋮</span>
              <input
                type="checkbox"
                checked={!row.hidden}
                aria-label={`${t("Show")}: ${row.displayName}`}
                onchange={(e) => run(settings.setHidden(row.id, !e.currentTarget.checked))}
              />
              <TargetIcon icon={row.icon} />
              {#if renaming === row.id}
                <input
                  type="text"
                  class="rename"
                  aria-label={t("Name")}
                  bind:value={renameText}
                  placeholder={row.name}
                  onblur={() => commitRename(row)}
                  onkeydown={(e) => {
                    if (e.key === "Enter") commitRename(row);
                    if (e.key === "Escape") renaming = null;
                  }}
                />
              {:else}
                <span class="name" role="button" tabindex="0" title={row.name} ondblclick={() => startRename(row)}
                  onkeydown={(e) => e.key === "F2" && startRename(row)}>{row.displayName}</span
                >
              {/if}
              <button
                class={["recorder keycap", { custom: row.hotkey !== null, recording: recording === row.id }]}
                aria-label={`${t("Key")}: ${row.effectiveKey ?? "—"}`}
                onclick={(e) => {
                  e.stopPropagation();
                  recording = recording === row.id ? null : row.id;
                }}
                onkeydown={(e) => recording === row.id && onRecorderKey(e, row)}
                onblur={() => recording === row.id && (recording = null)}
              >
                {recording === row.id ? t("Press a key") : (row.effectiveKey?.toUpperCase() ?? "—")}
              </button>
              <button
                class={["subtle star", { on: row.isDefault }]}
                aria-label={t("Default target")}
                aria-pressed={row.isDefault}
                onclick={() => run(settings.toggleDefault(row.id))}>{row.isDefault ? "★" : "☆"}</button
              >
            </div>
          {/each}
          <div
            class={[
              "drop-end",
              { "drop-before": dropAt === view.rows.length && dragFrom !== null && dragFrom !== view.rows.length - 1 },
            ]}
            role="presentation"
            ondragover={(e) => {
              e.preventDefault();
              dropAt = view!.rows.length;
            }}
            ondrop={(e) => {
              e.preventDefault();
              onDrop(view!.rows.length);
            }}
          ></div>
        </div>

        {#if notice}<p class="notice" role="status">{notice}</p>{/if}

        {#if view.unlistedExtraApps.length > 0}
          <div class="unlisted">
            <p class="secondary">{t("Added apps that aren't listed:")}</p>
            {#each view.unlistedExtraApps as app (app.exe)}
              <div class="row">
                <span title={app.exe}>{app.name}</span>
                <button class="subtle" onclick={() => run(settings.removeExtraApp(app.exe))}>{t("Remove")}</button>
              </div>
            {/each}
          </div>
        {/if}

        <div class="bar">
          <button onclick={() => run(settings.addExtraApp())}>{t("Add App…")}</button>
          <span class="secondary">{t("Drag to sort. Esc cancels a key, Delete removes it.")}</span>
        </div>
      </section>
    {:else if tab === "rules"}
      <section class="pane rules">
        <p class="secondary">{t("Links that fit a rule open straight in its target, without the picker.")}</p>
        <div class="list" role="list" aria-label={t("Rules")}>
          <!-- Keyed by place, so an edit doesn't rebuild the row under an open menu or a host being typed. -->
          {#each view.rules as rule (rule.index)}
            <div role="listitem" class="rule">
              <span class="secondary word">{t("Links from")}</span>
              <span class="app-icon">
                {#if rule.appIcon}<img src={rule.appIcon} alt="" />{/if}
              </span>
              <select
                class="app"
                aria-label={t("App for rule {n}", { n: rule.index + 1 })}
                title={rule.app ?? t("Links from any app")}
                value={appChoice(rule.app)}
                onchange={(e) => setRuleApp(e.currentTarget, rule)}
              >
                <option value="">{t("any app")}</option>
                {#each view.ruleApps as app (app.id)}
                  <option value={app.id}>{app.name}</option>
                {/each}
                <option value={CHOOSE}>{t("Choose Program…")}</option>
              </select>
              <span class="secondary word">{t("to")}</span>
              <input
                type="text"
                class={["host", { invalid: !rule.canMatch }]}
                aria-label={t("Host for rule {n}", { n: rule.index + 1 })}
                title={hostHelp(rule)}
                placeholder={rule.app === null ? t("e.g. vpn.example.com") : t("any host")}
                value={rule.host ?? ""}
                onkeydown={(e) => {
                  if (e.key === "Enter") e.currentTarget.blur();
                }}
                onchange={(e) => setRuleHost(e.currentTarget, rule)}
              />
              <span class="secondary word">{t("open in")}</span>
              <select
                aria-label={t("Target for rule {n}", { n: rule.index + 1 })}
                value={rule.target}
                onchange={(e) => setRuleTarget(e.currentTarget, rule)}
              >
                {#if rule.targetName === null}
                  <option value={rule.target}>{t("Not found")}</option>
                {/if}
                {#each view.rows as row (row.id)}
                  <option value={row.id}>{row.displayName}</option>
                {/each}
              </select>
              <button
                class="subtle remove"
                title={t("Remove")}
                aria-label={t("Remove rule {n}", { n: rule.index + 1 })}
                onclick={() => run(settings.removeRule(rule.index))}>✕</button
              >
            </div>
          {:else}
            <p class="empty">{t("No rules")}</p>
          {/each}
        </div>
        <div class="bar">
          <button disabled={adding} onclick={openNewRule}>+ {t("Add a rule")}</button>
        </div>
        {#if adding}
          <!-- Esc closes the form from any of its controls. -->
          <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
          <form
            class="new-rule"
            aria-label={t("New Rule")}
            onkeydown={(e) => {
              if (e.key === "Escape") closeNewRule();
            }}
            onsubmit={(e) => {
              e.preventDefault();
              addRule();
            }}
          >
            <h3 class="secondary">{t("New Rule")}</h3>
            <div class="sentence">
              <span class="secondary word">{t("Links from")}</span>
              <select
                class="app"
                aria-label={t("From")}
                value={appChoice(draftApp)}
                onchange={(e) => setDraftApp(e.currentTarget)}
              >
                <option value="">{t("any app")}</option>
                {#each view.ruleApps as app (app.id)}
                  <option value={app.id}>{app.name}</option>
                {/each}
                <option value={CHOOSE}>{t("Choose Program…")}</option>
              </select>
              <span class="secondary word">{t("to")}</span>
              <input
                type="text"
                class="host"
                aria-label={t("Host")}
                placeholder={draftApp === null ? t("e.g. vpn.example.com") : t("any host")}
                bind:this={draftHostInput}
                bind:value={draftHost}
                oninput={clearDraftNote}
              />
              <span class="secondary word">{t("open in")}</span>
              <select aria-label={t("Target")} value={newTarget} onchange={(e) => (draftTarget = e.currentTarget.value)}>
                {#each view.rows as row (row.id)}
                  <option value={row.id}>{row.displayName}</option>
                {/each}
              </select>
            </div>
            <div class="buttons">
              <button type="button" onclick={closeNewRule}>{t("Cancel")}</button>
              <button
                type="submit"
                class="accent"
                disabled={(draftApp === null && !draftHost.trim()) || newTarget === null}>{t("Add")}</button
              >
            </div>
          </form>
        {/if}
        {#if ruleError}
          <p class="error" role="alert">{ruleError}</p>
        {/if}
        {#if view.configUnreadable}
          <p class="error">{t("The configuration file can't be read; defaults are in use.")}</p>
        {/if}
        <p class="secondary">
          {t("If several rules fit, the more specific one wins. A host must match exactly (www. counts).")}
        </p>
      </section>
    {:else if tab === "advanced"}
      <section class="pane">
        <div class="card column">
          <h2>{t("Zen profile")}</h2>
          <p class="path">{view.zenProfilePath ?? t("Zen's default profile")}</p>
          <div class="row start">
            <button onclick={() => run(settings.pickZenProfile())}>{t("Choose Folder…")}</button>
            {#if view.zenProfilePath}
              <button onclick={() => run(settings.setZenProfile(null))}>{t("Use Default")}</button>
            {/if}
          </div>
        </div>
        <div class="card column">
          <h2>{t("Configuration file")}</h2>
          <p class="path">{view.configPath}</p>
          {#if view.configUnreadable}
            <p class="error">{t("The configuration file can't be read; defaults are in use.")}</p>
          {/if}
          <div class="row start">
            <button onclick={() => settings.revealConfig()}>{t("Show in Explorer")}</button>
          </div>
        </div>
      </section>
    {/if}

    {#if menu}
      {const row = $derived(menu.row)}
      <div class="menu" role="menu" style:left="{menu.x}px" style:top="{menu.y}px">
        <button role="menuitem" class="subtle" onclick={() => startRename(row)}>{t("Rename")}</button>
        <button role="menuitem" class="subtle" onclick={() => run(settings.toggleDefault(row.id))}>
          {row.isDefault ? t("Remove as Default Target") : t("Make Default Target")}
        </button>
        <button role="menuitem" class="subtle" onclick={() => run(settings.setHidden(row.id, !row.hidden))}>
          {row.hidden ? t("Show in Picker") : t("Hide in Picker")}
        </button>
        {#if row.extraApp}
          <button role="menuitem" class="subtle" onclick={() => run(settings.removeExtraApp(row.extraApp!))}>
            {t("Remove App")}
          </button>
        {/if}
      </div>
    {/if}
  </div>
{/if}

<style>
  .window {
    height: 100vh;
    display: flex;
    flex-direction: column;
  }

  .tabs {
    display: flex;
    gap: 4px;
    padding: 10px 16px 6px;
  }

  .tab {
    position: relative;
    padding: 6px 12px;
    color: var(--text-2);
  }

  .tab.active {
    color: var(--text);
    font-weight: 600;
  }

  .tab.active::after {
    content: "";
    position: absolute;
    left: 50%;
    bottom: 2px;
    width: 16px;
    height: 3px;
    margin-left: -8px;
    border-radius: 2px;
    background: var(--accent);
  }

  .pane {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: 8px 16px 16px;
    display: flex;
    flex-direction: column;
    gap: 4px;
  }

  .card {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    padding: 14px 16px;
    border-radius: 6px;
    background: var(--card);
    border: 1px solid var(--card-border);
  }

  .card.column {
    flex-direction: column;
    align-items: stretch;
    gap: 8px;
  }

  .row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
  }

  .row.start {
    justify-content: flex-start;
  }

  .row.inner {
    padding-top: 8px;
    border-top: 1px solid var(--divider);
  }

  h2 {
    margin: 0;
    font-size: 14px;
    font-weight: 400;
  }

  p {
    margin: 2px 0 0;
    font-size: 12px;
    color: var(--text-2);
  }

  .secondary {
    font-size: 12px;
    color: var(--text-2);
  }

  .error {
    color: #c42b1c;
  }

  .card.warning {
    background: rgb(252 225 0 / 0.14);
  }

  .path {
    font-family: "Cascadia Mono", Consolas, monospace;
    word-break: break-all;
    user-select: text;
    -webkit-user-select: text;
  }

  .toggle {
    appearance: none;
    width: 40px;
    height: 20px;
    border-radius: 10px;
    border: 1px solid var(--text-2);
    position: relative;
    flex: none;
    transition: background 0.1s;
  }

  .toggle::after {
    content: "";
    position: absolute;
    top: 3px;
    left: 3px;
    width: 12px;
    height: 12px;
    border-radius: 50%;
    background: var(--text-2);
    transition: transform 0.1s;
  }

  .toggle:checked {
    background: var(--accent);
    border-color: var(--accent);
  }

  .toggle:checked::after {
    transform: translateX(20px);
    background: #fff;
  }

  .targets {
    gap: 8px;
  }

  .list {
    border-radius: 6px;
    background: var(--card);
    border: 1px solid var(--card-border);
    padding: 4px;
  }

  .target {
    display: flex;
    align-items: center;
    gap: 10px;
    height: 40px;
    padding: 0 6px;
    border-radius: 4px;
    border-top: 2px solid transparent;
  }

  .target:hover {
    background: var(--subtle-hover);
  }

  .target.hidden .name {
    color: var(--text-3);
  }

  .drop-before {
    border-top-color: var(--accent);
  }

  .drop-end {
    height: 6px;
    border-top: 2px solid transparent;
  }

  .handle {
    color: var(--text-3);
    letter-spacing: -3px;
    cursor: grab;
    width: 12px;
  }

  .name {
    flex: 1;
    min-width: 0;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .rename {
    flex: 1;
    min-height: 28px;
    padding: 2px 8px;
  }

  .recorder {
    border: 1px solid transparent;
    min-height: 26px;
    height: 26px;
    min-width: 34px;
    padding: 0 8px;
    color: var(--text-3);
  }

  .recorder.custom {
    color: var(--text);
  }

  .recorder.recording {
    border-color: var(--accent);
    color: var(--accent);
  }

  .star {
    min-height: 28px;
    width: 32px;
    padding: 0;
    color: var(--text-3);
    font-size: 16px;
  }

  .star.on {
    color: #e0a800;
  }

  .notice {
    padding: 6px 10px;
    border-radius: 4px;
    background: var(--card);
    color: var(--text);
  }

  .unlisted {
    padding: 8px 12px;
    border-radius: 6px;
    background: var(--card);
  }

  .bar {
    display: flex;
    align-items: center;
    gap: 12px;
  }

  .rules {
    gap: 8px;
  }

  .rule {
    display: flex;
    align-items: center;
    gap: 8px;
    height: 40px;
    padding: 0 6px;
    border-radius: 4px;
  }

  .word {
    white-space: nowrap;
  }

  .new-rule {
    display: flex;
    flex-direction: column;
    gap: 8px;
    padding: 10px;
    border: 1px dashed var(--card-border);
    border-radius: 6px;
  }

  .new-rule h3 {
    margin: 0;
    font-size: 11px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }

  .sentence {
    display: flex;
    align-items: center;
    gap: 8px;
  }

  .new-rule .buttons {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
  }

  /* Narrower menus than elsewhere, so the host keeps room between the sentence's words. */
  .pane.rules select {
    width: 120px;
    min-width: 90px;
    flex-shrink: 1;
  }

  .rules .host {
    min-width: 100px;
  }

  .rule:hover {
    background: var(--subtle-hover);
  }

  .empty {
    padding: 10px 6px;
  }

  .app-icon {
    width: 20px;
    height: 20px;
    flex: none;
  }

  .app-icon img {
    width: 20px;
    height: 20px;
  }

  .rule .host {
    border-color: transparent;
    background: transparent;
  }

  .rule .host:hover,
  .rule .host:focus {
    border-color: var(--control-border);
    background: var(--control);
  }

  .rule .host.invalid {
    color: #c42b1c;
  }

  select.app {
    width: 160px;
  }

  select {
    font: inherit;
    color: var(--text);
    background: var(--control);
    border: 1px solid var(--control-border);
    border-bottom-color: var(--control-border-bottom);
    border-radius: 4px;
    padding: 4px 8px;
    min-height: 32px;
    width: 200px;
    flex: none;
  }

  .host {
    flex: 1;
    min-width: 0;
  }

  .remove {
    min-height: 28px;
    width: 32px;
    padding: 0;
    color: var(--text-3);
  }

  .menu {
    position: fixed;
    z-index: 10;
    display: flex;
    flex-direction: column;
    min-width: 200px;
    padding: 4px;
    border-radius: 8px;
    background: var(--fallback-bg);
    border: 1px solid var(--divider);
    box-shadow: 0 8px 16px rgb(0 0 0 / 0.14);
  }

  .menu button {
    text-align: left;
    min-height: 30px;
  }
</style>
