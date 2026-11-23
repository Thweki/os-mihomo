{#
 # os-mihomo 二次开发 —— 概览（仪表盘）
 #
 # 全部数据经 /api/mihomo/* 由服务端从 loopback 控制器取回；
 # 页面不包含 iframe，也不要求浏览器直连 :9090。
 #
 # Copyright (C) 2026  os-mihomo contributors
 # All rights reserved.
 # 详见 models/OPNsense/Mihomo/Config.php 头部的 BSD 许可条款。
 #}
{% set lang = mihomoLang %}
{{ partial('OPNsense/Mihomo/layout_style') }}


<script src="{{ cache_safe('/ui/js/chart.umd.min.js') }}"></script>
<script src="{{ cache_safe('/js/mihomo/ui.js') }}"></script>

<script>
    $(document).ready(function () {
        /* ------------------------------------------------------------------ *
         * 工具函数
         * ------------------------------------------------------------------ */
        function fmtBytes(bytes) {
            return MihomoUI.formatBytes(bytes);
        }

        function fmtRate(bytesPerSecond) {
            return fmtBytes(bytesPerSecond) + '/s';
        }

        function fmtCount(value) {
            return (Number(value) || 0).toLocaleString();
        }

        function actionFailed(data) {
            $('#dashboard-action-state').text(MihomoUI.decodeApiText(data && data.message) || {{ lang._('The operation failed. Please try again.') | json_encode }});
        }

        function delayClass(delay) {
            if (delay === null || delay === undefined || delay <= 0) {
                return 'label-danger';
            } else if (delay < 200) {
                return 'label-success';
            } else if (delay < 500) {
                return 'label-warning';
            }
            return 'label-danger';
        }

        function delayText(delay) {
            if (delay === null || delay === undefined) {
                return '—';
            } else if (delay <= 0) {
                return ({{ lang._('timeout') | json_encode }});
            }
            return delay + ' ms';
        }

        /* ------------------------------------------------------------------ *
         * 服务状态：使用 OPNsense 标准服务控件（页面标题右侧）
         * ------------------------------------------------------------------ */
        updateServiceControlUI('mihomo');

        /* ------------------------------------------------------------------ *
         * 服务状态提示（标准控件在标题栏；这里补充 disabled 状态的说明）
         * ------------------------------------------------------------------ */
        function loadServiceState(done) {
            ajaxGet('/api/mihomo/service/status', {}, function (data, status) {
                const ok = status === 'success' && data && data.status;
                if (done) { done(!!ok); }
                if (!ok) { return; }
                const $box = $('#mihomo-service-state');
                if (data['status'] === 'disabled') {
                    $box.html('<div class="alert alert-warning">'
                        + '<i class="fa fa-power-off fa-fw"></i> '
                        + ('<b>' + {{ lang._('The service is not enabled at boot.') | json_encode }} + '</b> ')
                        + '<a href="/ui/mihomo/settings">' + {{ lang._('Settings') | json_encode }} + '</a>'
                        + '</div>');
                } else if (data['status'] === 'stopped') {
                    $box.html('<div class="alert alert-danger">'
                        + '<i class="fa fa-stop-circle fa-fw"></i> '
                        + ({{ lang._('Service stopped.') | json_encode }})
                        + '</div>');
                } else {
                    $box.empty();
                }
            });
        }

        /* ------------------------------------------------------------------ *
         * 运行态概览
         * ------------------------------------------------------------------ */
        let gTrafficChart = null;
        function initCompactOverview() {
            const key = 'mihomo.overview.compact.v1';
            const toggle = document.getElementById('compact-overview');
            const overview = document.getElementById('mihomo-overview');
            function apply(enabled) {
                toggle.checked = enabled;
                overview.classList.toggle('mihomo-compact', enabled);
                if (gTrafficChart) { gTrafficChart.resize(); }
            }
            let enabled = false;
            try { enabled = window.localStorage.getItem(key) === '1'; } catch (error) { /* Optional preference. */ }
            apply(enabled);
            toggle.addEventListener('change', function () {
                apply(toggle.checked);
                try {
                    if (toggle.checked) { window.localStorage.setItem(key, '1'); }
                    else { window.localStorage.removeItem(key); }
                } catch (error) { /* Keep the layout usable when storage is unavailable. */ }
            });
        }
        initCompactOverview();
        let processMemory = null;
        $(document).on('mihomo:runtime', function (event, data) {
            processMemory = data.process && data.process.rss > 0 ? data.process.rss : null;
            $('#stat-memory').text(processMemory !== null ? fmtBytes(processMemory) : {{ lang._('Unavailable') | json_encode }});
            renderCoreTiming(data);
        });
        $(document).on('mihomo:runtime-unavailable', function () { renderCoreTiming({}); });
        function renderCoreTiming(data) {
            const unavailable = {{ lang._('Unavailable') | json_encode }};
            const uptime = MihomoUI.formatUptime(data.process && data.process.uptime_seconds);
            $('#stat-uptime').text(uptime === null ? unavailable : uptime);
            const timestamp = data.last_reload_at;
            const date = new Date(timestamp * 1000);
            $('#stat-last-reload').text(Number.isSafeInteger(timestamp) && timestamp > 0 && Number.isFinite(date.getTime())
                ? date.toLocaleString() : unavailable);
        }
        let storedHistory = [];
        try { storedHistory = JSON.parse(sessionStorage.getItem('mihomo.traffic.v1') || '[]'); } catch (error) { /* Optional cache. */ }
        const trafficHistory = new MihomoUI.TrafficHistory(storedHistory);
        let trafficRange = 60;
        // Reuse locale formatters across every label and polling redraw.
        const trafficTimeWithSeconds = new Intl.DateTimeFormat([], {hour: '2-digit', minute: '2-digit', second: '2-digit'});
        const trafficTimeWithoutSeconds = new Intl.DateTimeFormat([], {hour: '2-digit', minute: '2-digit'});
        let lastMetadata = 0;
        let lastHistorySave = 0;
        function drawTraffic() {
            if (!gTrafficChart) { return; }
            const samples = trafficHistory.window(trafficRange, Date.now());
            const timeFormat = trafficRange <= 300 ? trafficTimeWithSeconds : trafficTimeWithoutSeconds;
            gTrafficChart.data.labels = samples.map(function (point) {
                return timeFormat.format(point.time);
            });
            gTrafficChart.data.datasets[0].data = samples.map(function (point) { return point.down; });
            gTrafficChart.data.datasets[1].data = samples.map(function (point) { return point.up; });
            gTrafficChart.update('none');
            $('#traffic-history-note').text(samples.length < 2
                ? {{ lang._('Waiting for traffic samples.') | json_encode }}
                : '');
        }

        $('#traffic-range').on('change', function () {
            trafficRange = Number(this.value);
            drawTraffic();
        });

        let latestTotals = null;
        const trafficTotals = new MihomoUI.TrafficTotals();
        let trafficTotalsStatus = null;
        function renderTrafficTotals() {
            const rawBytes = $('#traffic-totals-bytes').prop('checked');
            const totals = trafficTotals.values();
            const download = trafficTotals.baseline ? totals?.download : latestTotals?.downloadTotal;
            const upload = trafficTotals.baseline ? totals?.upload : latestTotals?.uploadTotal;
            $('#stat-download').text(MihomoUI.formatTrafficTotal(download, rawBytes));
            $('#stat-upload').text(MihomoUI.formatTrafficTotal(upload, rawBytes));
            $('#reset-traffic-totals').prop('disabled', !totals);
            $('#restore-traffic-totals').prop('disabled', !trafficTotals.baseline);
            const status = trafficTotals.baseline
                ? {{ lang._('Since reset (this page)') | json_encode }}
                : trafficTotals.restarted
                    ? {{ lang._('Core counters decreased; showing core totals.') | json_encode }}
                    : {{ lang._('Core totals') | json_encode }};
            if (status !== trafficTotalsStatus) {
                $('#traffic-totals-note').text(status);
                trafficTotalsStatus = status;
            }
        }
        // Page visit only; also reset browsers that restore checkbox state on reload.
        $('#traffic-totals-bytes').prop('checked', false).on('change', renderTrafficTotals);
        $('#reset-traffic-totals').on('click', function () {
            trafficTotals.reset();
            renderTrafficTotals();
        });
        $('#restore-traffic-totals').on('click', function () {
            trafficTotals.restore();
            renderTrafficTotals();
        });

        let renderedClients;
        function renderClients(summary) {
            const snapshot = JSON.stringify(summary || null);
            if (snapshot === renderedClients) { return; }
            MihomoUI.renderConnectionClients(document.getElementById('client-traffic'), summary, {
                source: {{ lang._('Source IP') | json_encode }},
                connections: {{ lang._('Active Connections') | json_encode }},
                download: {{ lang._('Download') | json_encode }},
                upload: {{ lang._('Upload') | json_encode }},
                shown: {{ lang._('Clients shown') | json_encode }},
                unknown: {{ lang._('Unknown source') | json_encode }},
                empty: {{ lang._('No active connections.') | json_encode }},
                unavailable: {{ lang._('Client traffic is unavailable.') | json_encode }}
            });
            renderedClients = snapshot;
        }

        function renderOverview(data) {
            const runtime = data['runtime'] || {};
            const controller = data['controller'] || {};
            const config = data['config'] || {};
            renderClients(runtime.ready && controller.alive ? runtime.clients : null);

            if (!runtime.ready || !controller.alive) {
                $('#stat-rules').text({{ lang._('Unavailable') | json_encode }});
                lastMetadata = 0;
            } else if (Object.prototype.hasOwnProperty.call(runtime, 'ruleCount')) {
                $('#stat-rules').text(Number.isSafeInteger(runtime.ruleCount) && runtime.ruleCount >= 0
                    ? fmtCount(runtime.ruleCount) : {{ lang._('Unavailable') | json_encode }});
            }

            $('#stat-connections').text(fmtCount(runtime['connections']));
            latestTotals = runtime;
            trafficTotals.update(runtime['downloadTotal'], runtime['uploadTotal'], runtime['ready'] && controller['alive']);
            renderTrafficTotals();
            $('#stat-memory').text(processMemory !== null ? fmtBytes(processMemory) : {{ lang._('Unavailable') | json_encode }});

            if (controller['alive']) {
                if (controller.version !== undefined) { $('#mihomo-version').text(controller.version || '—'); }
            } else {
                $('#mihomo-version').text(({{ lang._('not running') | json_encode }}));
            }

            if (runtime.mode !== undefined && !$('#mode-select').data('user-changed')) {
                $('#mode-select').val(runtime['mode'] || '');
            }
            renderModeHint();

            const now = Date.now();
            const rate = trafficHistory.add(now, runtime['downloadTotal'], runtime['uploadTotal'], runtime['ready'] && controller['alive']);
            $('#stat-rate-down').text(rate.down === null ? '—' : fmtRate(rate.down));
            $('#stat-rate-up').text(rate.up === null ? '—' : fmtRate(rate.up));
            if (now - lastHistorySave > 10000) {
                try { sessionStorage.setItem('mihomo.traffic.v1', JSON.stringify(trafficHistory.samples)); } catch (error) { /* Storage may be disabled. */ }
                lastHistorySave = now;
            }
            drawTraffic();
        }

        function loadOverview(done) {
            const metadata = Date.now() - lastMetadata >= 30000;
            ajaxGet('/api/mihomo/dashboard/overview', {metadata: metadata ? 1 : 0}, function (data, status) {
                const ok = status === 'success' && data && data.runtime;
                if (ok) {
                    if (metadata) { lastMetadata = Date.now(); }
                    renderOverview(data);
                } else {
                    trafficTotals.update(null, null, false);
                    renderTrafficTotals();
                    renderClients(null);
                    $('#stat-rules').text({{ lang._('Unavailable') | json_encode }});
                    lastMetadata = 0;
                    trafficHistory.add(Date.now(), null, null, false);
                    $('#stat-rate-down, #stat-rate-up').text('—');
                    drawTraffic();
                }
                if (done) { done(!!ok && data.runtime.ready); }
            });
        }

        /* ------------------------------------------------------------------ *
         * 代理分组
         * ------------------------------------------------------------------ */
        const favorites = new MihomoUI.ProxyFavorites();
        let nodeOrder = 'config';
        const proxyNotes = new MihomoUI.ProxyNotes();
        const collapsedGroups = new Set(); // Page visit only; reload starts expanded.
        let latestGroups = null;
        let renderedGroups = null;
        let proxyQuery = '';
        const hiddenProxyNames = new Set(); // Page visit only; never persisted.
        let showHiddenProxies = false;
        function updateTestAll() {
            $('#test-all-groups').prop('disabled', testing || !latestGroups || !latestGroups.ready
                || !(latestGroups.groups || []).some(group => (group.members || []).length > 0));
        }
        function renderGroups(data) {
            latestGroups = data;
            updateTestAll();
            const $box = $('#proxy-groups');
            if (!data['ready']) {
                renderedGroups = null;
                $('#proxy-filter-state').empty();
                $box.html('<div class="text-muted" style="padding: 12px;">'
                    + ('<i class="fa fa-plug fa-fw"></i> ' + {{ lang._('The controller is not reachable. Start the service to see proxy groups.') | json_encode }})
                    + '</div>');
                return;
            }
            const groups = data['groups'] || [];
            if (groups.length === 0) {
                renderedGroups = null;
                $('#proxy-filter-state').empty();
                $box.html(('<div class="text-muted" style="padding: 12px;">' + {{ lang._('No proxy groups are defined in the configuration.') | json_encode }} + '</div>'));
                return;
            }

            // Polls return fresh objects; retain the DOM while their data is unchanged.
            const snapshot = JSON.stringify([groups, proxyQuery, [...hiddenProxyNames], showHiddenProxies]);
            if (snapshot === renderedGroups) { return; }
            const visible = MihomoUI.filterProxyGroups(groups, proxyQuery);
            $('#proxy-filter-state').text(proxyQuery
                ? (hiddenProxyNames.size && !showHiddenProxies
                    ? {{ lang._('Name matches before hiding') | json_encode }}
                    : {{ lang._('Visible proxy entries') | json_encode }}) + ': ' + visible.matched + '/' + visible.total : '');
            if (!visible.groups.length) {
                const message = MihomoUI.element($box[0].ownerDocument, 'div', {class: 'text-muted', style: 'padding:12px;'},
                    {{ lang._('No proxy names match the filter.') | json_encode }});
                $box[0].replaceChildren(message);
                renderedGroups = snapshot;
                return;
            }
            MihomoUI.renderProxyGroups($box[0], visible.groups, {
                memberCount: {{ lang._('Members: %s') | json_encode }},
                emptyGroup: {{ lang._('No usable proxies') | json_encode }},
                emptyGroupHint: {{ lang._('No forwarding candidate in the reported members and latest latency results, including nested groups. Untested or missing results are unknown; DIRECT is usable. This is not a live connectivity check.') | json_encode }},
                collapseGroup: {{ lang._('Collapse group') | json_encode }},
                expandGroup: {{ lang._('Expand group') | json_encode }},
                testGroup: {{ lang._('Test all nodes in this group') | json_encode }},
                testNode: {{ lang._('Test node latency') | json_encode }},
                copyName: {{ lang._('Copy proxy name') | json_encode }},
                copySelection: {{ lang._('Copy group selection') | json_encode }},
                latencyHistory: {{ lang._('Recent latency, oldest first') | json_encode }},
                resetGroup: {{ lang._('Resume automatic selection') | json_encode }},
                favoriteGroup: {{ lang._('Favorite group') | json_encode }},
                favoriteProxy: {{ lang._('Favorite proxy') | json_encode }},
                editNote: {{ lang._('Edit local note') | json_encode }},
                hideProxy: {{ lang._('Hide proxy until reload') | json_encode }},
                restoreProxy: {{ lang._('Restore proxy') | json_encode }},
                allHidden: {{ lang._('All matching proxies in this group are hidden.') | json_encode }}
            }, delayText, delayClass, favorites, nodeOrder, collapsedGroups,
                {hiddenNames: hiddenProxyNames, showHidden: showHiddenProxies}, proxyNotes);
            if (testing) { $('#proxy-groups .cmd-test, #proxy-groups .cmd-test-group').prop('disabled', true); }
            if (selecting) { $('#proxy-groups .cmd-select, #proxy-groups .cmd-reset-group').prop('disabled', true); }
            renderedGroups = snapshot;
        }

        $('#proxy-filter').on('input', function () {
            proxyQuery = MihomoUI.normalizeProxyQuery(this.value);
            if (latestGroups) { renderGroups(latestGroups); }
        });
        $('#proxy-filter-clear').on('click', function () {
            $('#proxy-filter').val('').trigger('input').trigger('focus');
        });

        let exportingSelections = false;
        $('#export-selections').on('click', function () {
            if (exportingSelections) { return; }
            exportingSelections = true;
            $('#export-selections').prop('disabled', true);
            $('#selection-export-panel').prop('hidden', true);
            $('#selection-export-text').val('');
            $('#selection-export-state').text({{ lang._('Reading current group selections…') | json_encode }});
            // A dedicated read avoids exporting stale polling data after a selection change.
            ajaxGet('/api/mihomo/dashboard/proxies', {}, function (data, status) {
                exportingSelections = false;
                $('#export-selections').prop('disabled', false);
                if (status !== 'success' || !data || !data.ready || !Array.isArray(data.groups)) {
                    $('#selection-export-state').text({{ lang._('Could not read current selections. Try exporting again.') | json_encode }});
                    return;
                }
                if (!data.groups.length) {
                    $('#selection-export-state').text({{ lang._('No proxy groups are defined in the configuration.') | json_encode }});
                    return;
                }
                const text = MihomoUI.exportSelections(data.groups, new Date().toISOString());
                $('#selection-export-panel').prop('hidden', false);
                const field = $('#selection-export-text').val(text)[0];
                field.focus();
                field.select();
                $('#selection-export-state').text({{ lang._('Copy the selected JSON with Ctrl+C or Command+C. Export again to refresh it.') | json_encode }});
            });
        });
        $('#selection-export-dismiss').on('click', function () {
            $('#selection-export-panel').prop('hidden', true);
            $('#selection-export-text').val('');
            $('#selection-export-state').empty();
            $('#export-selections')[0].focus();
        });

        let copying = false;
        $('#proxy-groups').on('click', '.cmd-copy', async function () {
            if (copying || this.disabled) { return; }
            copying = true;
            // Capture the clicked snapshot before polling can replace its button.
            const text = this.getAttribute('data-copy-text');
            $('#proxy-copy-fallback').prop('hidden', true);
            $('#proxy-copy-text').val('');
            $('#proxy-copy-state').text({{ lang._('Copying…') | json_encode }});
            const copied = await MihomoUI.copyText(text, navigator.clipboard);
            copying = false;
            $('#proxy-copy-state').text(copied
                ? {{ lang._('Copied to clipboard.') | json_encode }}
                : {{ lang._('Clipboard unavailable. Copy the selected text below.') | json_encode }});
            if (!copied) {
                $('#proxy-copy-fallback').prop('hidden', false);
                const field = $('#proxy-copy-text').val(text)[0];
                field.focus();
                field.select();
            }
        });
        $('#proxy-copy-dismiss').on('click', function () {
            $('#proxy-copy-fallback').prop('hidden', true);
            $('#proxy-copy-text').val('');
            $('#proxy-copy-state').empty();
        });

        function updateProxyVisibility() {
            $('#proxy-hidden-count').text(fmtCount(hiddenProxyNames.size));
            $('#proxy-restore-all').prop('disabled', !hiddenProxyNames.size);
            if (latestGroups) { renderGroups(latestGroups); }
        }
        $('#proxy-groups').on('click', '.cmd-hide-proxy', function () {
            const name = $(this).attr('data-name');
            if (hiddenProxyNames.has(name)) { hiddenProxyNames.delete(name); }
            else { hiddenProxyNames.add(name); }
            updateProxyVisibility();
        });
        $('#proxy-show-hidden').prop('checked', false).on('change', function () {
            showHiddenProxies = this.checked;
            updateProxyVisibility();
        });
        $('#proxy-restore-all').on('click', function () {
            $('#proxy-show-hidden').trigger('focus');
            hiddenProxyNames.clear();
            updateProxyVisibility();
        });

        let testing = false;
        let latencyBatch = null;
        $('#proxy-node-order').on('change', function () {
            nodeOrder = this.value;
            renderedGroups = null;
            if (latestGroups) { renderGroups(latestGroups); }
        });
        let autoTestEnabled = false, autoTestAttempted = false, autoTestCancelled = false;
        try { autoTestEnabled = sessionStorage.getItem('mihomo.autoTest.v1') === '1'; } catch (error) { /* Default off. */ }
        $('#auto-test-latency').prop('checked', autoTestEnabled).on('change', function () {
            autoTestEnabled = this.checked;
            if (!autoTestEnabled && autoTestAttempted) { autoTestCancelled = true; }
            try { sessionStorage.setItem('mihomo.autoTest.v1', autoTestEnabled ? '1' : '0'); } catch (error) { /* This page only. */ }
            if (autoTestEnabled && !autoTestAttempted) { groupsPoller.refresh(); }
        });

        let selecting = false, snapshotBusy = false, groupsRevision = 0;
        const snapshotErrors = {
            name: {{ lang._('Enter a snapshot name of 1 to 80 characters.') | json_encode }},
            duplicate: {{ lang._('That snapshot name already exists. Delete it first or choose another name.') | json_encode }},
            limit: {{ lang._('Up to 20 snapshots can be saved. Delete one first.') | json_encode }},
            empty: {{ lang._('No manual Selector groups are available to save.') | json_encode }},
            groups: {{ lang._('Could not read current selections. No changes were made.') | json_encode }}
        };
        let snapshotStore = null;
        function snapshotError(error) {
            $('#proxy-snapshot-state').text(snapshotErrors[error.message] || {{ lang._('Snapshot storage is unavailable or invalid. No snapshot was saved or deleted.') | json_encode }});
        }
        function listSnapshots(selected) {
            const list = document.getElementById('proxy-snapshot-list');
            list.replaceChildren(MihomoUI.element(document, 'option', {value: ''}, {{ lang._('Choose a snapshot') | json_encode }}));
            snapshotStore.read().forEach(item => list.appendChild(MihomoUI.element(document, 'option', {value: item.name}, item.name)));
            if (selected) { $('#proxy-snapshot-list').val(selected); }
        }
        try {
            snapshotStore = new MihomoUI.ProxySnapshots(window.localStorage);
            listSnapshots();
        } catch (error) { snapshotError(error); }
        function snapshotLock(busy) {
            snapshotBusy = busy;
            groupsRevision++;
            $('#proxy-snapshots input, #proxy-snapshots select, #proxy-snapshots button, #proxy-groups .cmd-select').prop('disabled', busy);
            if (!busy) { groupsPoller.refresh(); }
        }
        function readSnapshotGroups(callback) {
            snapshotLock(true);
            $('#proxy-snapshot-state').text({{ lang._('Reading current selections…') | json_encode }});
            ajaxGet('/api/mihomo/dashboard/proxies', {}, function (data, status) {
                if (status !== 'success' || !data || data.ready !== true || !Array.isArray(data.groups)) {
                    snapshotError(new Error('groups')); snapshotLock(false); return;
                }
                callback(data.groups);
            });
        }
        $('#proxy-snapshot-save').on('click', function () {
            if (snapshotBusy || selecting || testing) { return; }
            const name = $('#proxy-snapshot-name').val();
            readSnapshotGroups(function (groups) {
                try {
                    if (!snapshotStore) { throw new Error('storage'); }
                    const saved = snapshotStore.save(name, groups);
                    listSnapshots(saved);
                    $('#proxy-snapshot-state').text({{ lang._('Snapshot saved in this browser.') | json_encode }});
                } catch (error) { snapshotError(error); }
                snapshotLock(false);
            });
        });
        $('#proxy-snapshot-delete').on('click', function () {
            if (snapshotBusy || selecting || testing) { return; }
            const name = $('#proxy-snapshot-list').val();
            if (!name) { return; }
            try {
                snapshotStore.remove(name); listSnapshots();
                $('#proxy-snapshot-state').text({{ lang._('Snapshot deleted.') | json_encode }});
            } catch (error) { snapshotError(error); }
        });
        $('#proxy-snapshot-restore').on('click', function () {
            if (snapshotBusy || selecting || testing) { return; }
            let snapshot;
            try { snapshot = snapshotStore.read().find(item => item.name === $('#proxy-snapshot-list').val()); }
            catch (error) { snapshotError(error); return; }
            if (!snapshot) { return; }
            readSnapshotGroups(function (groups) {
                let plan;
                try { plan = MihomoUI.planProxySnapshot(snapshot, groups); }
                catch (error) { snapshotError(error); snapshotLock(false); return; }
                if (plan.missing.length) {
                    $('#proxy-snapshot-state').text({{ lang._('Restore blocked: missing groups, members or changed group types. No changes were made.') | json_encode }} + ' ' + plan.missing.join(', '));
                    snapshotLock(false); return;
                }
                if (!plan.changes.length) {
                    $('#proxy-snapshot-state').text({{ lang._('All saved selections are already active.') | json_encode }});
                    snapshotLock(false); return;
                }
                const preview = plan.changes.map(pair => pair.group + ': ' + pair.previous + ' → ' + pair.member).join('\n');
                if (!window.confirm({{ lang._('Restore these selections? This changes live routing. Other groups are left as they are.') | json_encode }} + '\n\n' + preview)) {
                    $('#proxy-snapshot-state').text({{ lang._('Restore cancelled. No changes were made.') | json_encode }});
                    snapshotLock(false); return;
                }
                let applied = 0;
                function restoreNext() {
                    const summary = {{ lang._('Selections applied') | json_encode }} + ': ' + applied + '/' + plan.changes.length;
                    $('#proxy-snapshot-state').text(summary);
                    if (applied === plan.changes.length) { snapshotLock(false); return; }
                    const pair = plan.changes[applied];
                    ajaxCall('/api/mihomo/dashboard/select_proxy', {group: pair.group, member: pair.member}, function (data, status) {
                        if (status === 'success' && data && data.status === 'ok') { applied++; restoreNext(); }
                        else {
                            $('#proxy-snapshot-state').text(summary + '. ' + {{ lang._('Restore stopped; this selection is unconfirmed. Earlier changes remain active. Check current groups before retrying:') | json_encode }} + ' ' + pair.group);
                            snapshotLock(false);
                        }
                    });
                }
                restoreNext();
            });
        });

        let autoSwitchGeneration = 0;
        const $autoSwitch = $('#proxy-autoswitch').prop('checked', false);
        function cancelAutoSwitch() { autoSwitchGeneration++; }
        $autoSwitch.on('change', cancelAutoSwitch);
        document.addEventListener('visibilitychange', function () { if (document.hidden) { cancelAutoSwitch(); } });
        window.addEventListener('pagehide', cancelAutoSwitch);
        // Keep the editor outside the polled group DOM so drafts survive refreshes.
        let noteName = null, noteFocusKey = null;
        function closeNoteEditor() {
            $('#proxy-note-editor').prop('hidden', true);
            $('#proxy-note-text').val('');
            noteName = null;
            const box = $('#proxy-groups')[0];
            const button = Array.from(box.querySelectorAll('button[data-focus-key]'))
                .find(node => node.getAttribute('data-focus-key') === noteFocusKey);
            (button || box).focus({preventScroll: true});
        }
        $('#proxy-groups').on('click', '.cmd-proxy-note', function () {
            noteName = $(this).attr('data-name');
            noteFocusKey = $(this).attr('data-focus-key');
            $('#proxy-note-name').text(noteName);
            $('#proxy-note-editor').prop('hidden', false);
            $('#proxy-note-text').val(proxyNotes.get(noteName))[0].focus();
        });
        $('#proxy-note-editor').on('submit', function (event) {
            event.preventDefault();
            if (noteName === null) { return; }
            const result = proxyNotes.set(noteName, $('#proxy-note-text').val());
            if (result === 'invalid') {
                $('#proxy-note-state').text({{ lang._('Use at most 160 characters for a local note.') | json_encode }});
                return;
            }
            $('#proxy-note-state').text(result === 'saved'
                ? {{ lang._('Local note saved.') | json_encode }}
                : {{ lang._('Note changes could not be saved in this browser. They will last only for this page visit.') | json_encode }});
            renderedGroups = null;
            if (latestGroups) { renderGroups(latestGroups); }
            closeNoteEditor();
        });
        $('#proxy-note-cancel').on('click', closeNoteEditor);
        $('#proxy-groups').on('click', '.cmd-collapse-group', function () {
            const name = $(this).attr('data-group');
            if (collapsedGroups.has(name)) { collapsedGroups.delete(name); }
            else { collapsedGroups.add(name); }
            renderedGroups = null;
            if (latestGroups) { renderGroups(latestGroups); }
        });
        $('#proxy-groups').on('click', '.cmd-favorite', function () {
            const saved = favorites.toggle($(this).attr('data-kind'), $(this).attr('data-name'));
            $('#proxy-favorites-state').text(saved ? '' : {{ lang._('Favorites could not be saved in this browser. They will last only for this page visit.') | json_encode }});
            renderedGroups = null;
            if (latestGroups) { renderGroups(latestGroups); }
        });
        function testNodes(names, groupName, automatic) {
            if (testing || selecting || snapshotBusy || !names.length) { return; }
            const group = groupName && latestGroups?.ready
                ? (latestGroups.groups || []).find(item => MihomoUI.decodeApiText(item.name) === groupName) : null;
            const autoSwitch = $autoSwitch.prop('checked') && group && group.type === 'Selector';
            const generation = autoSwitchGeneration, delays = new Map();
            const cancelled = () => generation !== autoSwitchGeneration || document.hidden || !$autoSwitch.prop('checked');
            $('#proxy-autoswitch-state').empty();
            testing = true;
            updateTestAll();
            $('#proxy-groups .cmd-test, #proxy-groups .cmd-test-group').prop('disabled', true);
            $('#stop-proxy-tests').prop('disabled', false);
            const progress = function (state) {
                let message = {{ lang._('Latency tests') | json_encode }} + ': ' + state.completed + '/' + state.total
                    + ' · ' + {{ lang._('Failed') | json_encode }} + ': ' + state.failed;
                if (state.cancelled) {
                    message += ' · ' + {{ lang._('Skipped') | json_encode }} + ': ' + state.skipped + ' · '
                        + (state.completed + state.skipped === state.total
                            ? {{ lang._('Tests stopped.') | json_encode }}
                            : {{ lang._('Stopping tests; waiting for active requests.') | json_encode }});
                }
                $('#proxy-test-state').text(message);
            };
            progress({completed: 0, total: names.length, failed: 0});
            const finish = function (state) {
                testing = false;
                latencyBatch = null;
                $('#stop-proxy-tests').prop('disabled', true);
                if (automatic && state.completed < names.length) {
                    $('#proxy-test-state').append(document.createTextNode(' · ' + {{ lang._('Automatic tests stopped; reload to run again.') | json_encode }}));
                }
                updateTestAll();
                $('#proxy-groups .cmd-test, #proxy-groups .cmd-test-group').prop('disabled', false);
                groupsPoller.refresh();
            };
            const skipped = function (state) {
                $('#proxy-autoswitch-state').text({{ lang._('Automatic switch skipped: cancelled, changed group, failed read, or no faster responding proxy.') | json_encode }});
                finish(state);
            };
            latencyBatch = MihomoUI.runLimited(names, 3, function (name, done) {
                ajaxCall('/api/mihomo/dashboard/test_delay', {name: name}, function (data, status) {
                    if (status === 'success' && data && data.status === 'ok') { delays.set(name, data.delay); }
                    done(status === 'success' && data && data.status === 'ok');
                });
            }, progress, function (state) {
                if (!autoSwitch) { finish(state); return; }
                if (state.cancelled || cancelled()) { skipped(state); return; }
                const member = MihomoUI.fastestProxy(group, delays);
                if (member === null) { skipped(state); return; }
                // Check membership and selection again after probing, before a live write.
                ajaxGet('/api/mihomo/dashboard/proxies', {}, function (data, status) {
                    const current = status === 'success' && data && data.ready
                        && (data.groups || []).find(item => MihomoUI.decodeApiText(item.name) === groupName);
                    if (cancelled() || selecting || !current
                        || MihomoUI.proxyGroupSignature(current) !== MihomoUI.proxyGroupSignature(group)) { skipped(state); return; }
                    selecting = true; groupsRevision++;
                    $('#proxy-groups .cmd-select').prop('disabled', true);
                    ajaxCall('/api/mihomo/dashboard/select_proxy', {group: groupName, member: member}, function (result, resultStatus) {
                        selecting = false; groupsRevision++;
                        $('#proxy-groups .cmd-select').prop('disabled', false);
                        if (resultStatus === 'success' && result && result.status === 'ok') {
                            $('#dashboard-action-state').empty();
                            $('#proxy-autoswitch-state').text({{ lang._('Automatically selected') | json_encode }} + ': ' + groupName + ' → ' + member);
                        } else { actionFailed(result); }
                        finish(state);
                    });
                });
            }, automatic ? () => autoTestEnabled && !autoTestCancelled && !document.hidden : undefined);
        }
        $('#stop-proxy-tests').on('click', function () {
            if (!testing || !latencyBatch) { return; }
            $(this).prop('disabled', true);
            cancelAutoSwitch();
            latencyBatch.cancel();
        });
        $('#proxy-groups').on('click', '.cmd-test', function () { testNodes([$(this).attr('data-name')]); });
        $('#proxy-groups').on('click', '.cmd-test-group', function () {
            // Filtering and collapsing only change the view, never the group probe scope.
            const groups = latestGroups && latestGroups.ready ? latestGroups.groups || [] : [];
            const groupName = $(this).attr('data-group');
            testNodes(MihomoUI.fullProxyGroupTestNames(groups, groupName, favorites, nodeOrder), groupName);
        });
        $('#test-all-groups').on('click', function () {
            if (!latestGroups || !latestGroups.ready) { return; }
            // Snapshot the displayed cards, including collapsed member lists.
            // Shared members need only one probe, regardless of group or order.
            const names = [];
            $('#proxy-groups .cmd-test').each(function () { names.push($(this).attr('data-name')); });
            testNodes(Array.from(new Set(names)));
        });
        function changeSelection(action, params) {
            if (selecting || snapshotBusy) { return; }
            cancelAutoSwitch();
            selecting = true; groupsRevision++;
            $('#proxy-groups .cmd-select, #proxy-groups .cmd-reset-group').prop('disabled', true);
            ajaxCall('/api/mihomo/dashboard/' + action, params, function (data, status) {
                selecting = false; groupsRevision++;
                $('#proxy-groups .cmd-select, #proxy-groups .cmd-reset-group').prop('disabled', false);
                if (status === 'success' && data && data.status === 'ok') { $('#dashboard-action-state').empty(); groupsPoller.refresh(); }
                else { actionFailed(data); }
            });
        }
        $('#proxy-groups').on('click', '.cmd-select', function () {
            const $item = $(this).closest('li');
            changeSelection('select_proxy', {group: $item.attr('data-group'), member: $item.attr('data-member')});
        });
        $('#proxy-groups').on('click', '.cmd-reset-group', function () {
            changeSelection('reset_proxy', {group: $(this).attr('data-group')});
        });

        function loadGroups(done) {
            if (testing || selecting || snapshotBusy) { done(true); return; }
            const revision = groupsRevision;
            ajaxGet('/api/mihomo/dashboard/proxies', {}, function (data, status) {
                if (revision !== groupsRevision) { done(true); return; }
                const ok = status === 'success' && data && data.ready;
                const health = ok && data.ready === true ? MihomoUI.summarizeProxyLatency(data.groups) : null;
                for (const key of ['responding', 'noPositive', 'unknown']) {
                    const value = health ? fmtCount(health[key]) : '—';
                    const $count = $('#proxy-health-' + key);
                    if ($count.text() !== value) { $count.text(value); }
                }
                const note = health ? '' : {{ lang._('Status unavailable') | json_encode }};
                const $summary = $('#proxy-health-state');
                if ($summary.text() !== note) { $summary.text(note); }
                if (data && status === 'success') { renderGroups(data); }
                if (!ok) {
                    latestGroups = null;
                    updateTestAll();
                    $('#proxy-test-state').text({{ lang._('Read failed. The last result is retained.') | json_encode }});
                }
                done(!!ok);
                if (ok && autoTestEnabled && !autoTestAttempted && !testing && !document.hidden && !autoTestCancelled) {
                    const names = MihomoUI.automaticTestNames(data.groups || []);
                    if (names.length) {
                        autoTestAttempted = true;
                        testNodes(names, null, true);
                    }
                }
            });
        }

        /* ------------------------------------------------------------------ *
         * 运行模式
         * ------------------------------------------------------------------ */
        function renderModeHint() {
            let hint = '';
            switch ($('#mode-select').val()) {
                case 'rule':
                    hint = {{ lang._('Rule-based: Mihomo follows matching rules to route or block traffic.') | json_encode }};
                    break;
                case 'global':
                    hint = {{ lang._('Global: traffic handled by Mihomo uses the GLOBAL group selection.') | json_encode }};
                    break;
                case 'direct':
                    hint = {{ lang._('Direct: traffic handled by Mihomo connects without a proxy.') | json_encode }};
                    break;
            }
            if ($('#mode-hint').text() !== hint) { $('#mode-hint').text(hint); }
        }

        $('#mode-select').change(function () {
            const mode = $(this).val();
            renderModeHint();
            $(this).data('user-changed', true);
            ajaxCall('/api/mihomo/dashboard/set_mode', { mode: mode }, function (data, status) {
                if (status === 'success' && data && data.status === 'ok') { $('#dashboard-action-state').empty(); }
                else { actionFailed(data); }
                lastMetadata = 0;
                overviewPoller.refresh();
                setTimeout(function () {
                    $('#mode-select').data('user-changed', false);
                    lastMetadata = 0; overviewPoller.refresh();
                }, 2000);
            });
        });

        function isCopyAddressText(text) {
            // The controller validates the IP; reject unexpected DOM values as well.
            return typeof text === 'string' && text.length <= 45 && /^[0-9a-f:.]+$/i.test(text);
        }

        function connectionAddressCell(column, row) {
            const source = column.id === 'source';
            const address = MihomoUI.decodeApiText(row[source ? 'sourceIP' : 'destinationIP']);
            const cell = MihomoUI.element(document, 'span', {}, MihomoUI.decodeApiText(row[column.id]));
            if (isCopyAddressText(address)) {
                const label = (source ? {{ lang._('Copy source IP address') | json_encode }} : {{ lang._('Copy destination IP address') | json_encode }}) + ': ' + address;
                const button = MihomoUI.element(document, 'button', {type: 'button', class: 'btn btn-xs btn-default cmd-copy-address',
                    style: 'margin-left:4px', 'data-address': address, 'aria-label': label, title: label});
                button.appendChild(MihomoUI.element(document, 'i', {class: 'fa fa-copy fa-fw', 'aria-hidden': 'true'}));
                cell.appendChild(button);
            }
            return cell.outerHTML;
        }

        let addressCopyAttempt = 0;
        let connectionCopyButton = null;
        function resetConnectionCopy() {
            $('#connection-copy-state').text('');
            $('#connection-copy-manual').prop('hidden', true);
            $('#connection-copy-value').val('');
        }
        $('#grid-connections').on('click', '.cmd-copy-address', async function (event) {
            event.stopPropagation();
            const address = this.getAttribute('data-address');
            if (!isCopyAddressText(address)) { return; }
            const attempt = ++addressCopyAttempt;
            connectionCopyButton = this;
            resetConnectionCopy();
            const copied = await MihomoUI.copyText(address, navigator.clipboard);
            if (attempt !== addressCopyAttempt) { return; }
            $('#connection-copy-state').text(copied
                ? {{ lang._('IP address copied.') | json_encode }}
                : {{ lang._('Clipboard unavailable. Copy the selected IP address manually.') | json_encode }});
            if (!copied) {
                $('#connection-copy-manual').prop('hidden', false);
                const field = $('#connection-copy-value').val(address)[0];
                field.focus();
                field.select();
            }
        });
        $('#connection-copy-dismiss').on('click', function () {
            ++addressCopyAttempt;
            resetConnectionCopy();
            if (connectionCopyButton && connectionCopyButton.isConnected) { connectionCopyButton.focus(); }
            connectionCopyButton = null;
        });

        /* ------------------------------------------------------------------ *
         * 活动连接表格
         * ------------------------------------------------------------------ */
        function showConnectionDetails(row) {
            const details = MihomoUI.element(document, 'div');
            details.appendChild(MihomoUI.element(document, 'p', {class: 'text-muted'},
                {{ lang._('Snapshot from the connection list. Refresh the list to inspect newer data.') | json_encode }}));
            const fields = MihomoUI.element(document, 'dl');
            [
                [{{ lang._('Host') | json_encode }}, row.host],
                [{{ lang._('Source') | json_encode }}, row.source],
                [{{ lang._('Destination') | json_encode }}, row.destination],
                [{{ lang._('Network') | json_encode }}, row.network],
                [{{ lang._('Type') | json_encode }}, row.type],
                [{{ lang._('Rule') | json_encode }}, row.rule],
                [{{ lang._('Rule value') | json_encode }}, row.rulePayload],
                [{{ lang._('Chain') | json_encode }}, row.chain]
            ].forEach(function (field) {
                fields.appendChild(MihomoUI.element(document, 'dt', {}, field[0]));
                fields.appendChild(MihomoUI.element(document, 'dd', {style: 'white-space:pre-wrap; overflow-wrap:anywhere; margin-bottom:10px;'},
                    MihomoUI.decodeApiText(field[1]) || '—'));
            });
            details.appendChild(fields);
            BootstrapDialog.show({title: {{ lang._('Connection details') | json_encode }}, message: $(details)});
        }

        let connectionsReady = false;
        let closingVisible = false, connectionsLoading = true;
        function visibleConnectionIds() {
            const ids = new Set();
            $('#grid-connections tbody .cmd-close-connection').each(function () {
                const id = $(this).attr('data-id');
                // Empty IDs mean "close all" to the existing endpoint.
                if (typeof id === 'string' && id.trim() !== '' && !/[\x00-\x1f\x7f]/.test(id)) { ids.add(id); }
            });
            return Array.from(ids);
        }
        function updateConnectionActions() {
            $('#close-visible-connections').prop('disabled', closingVisible || connectionsLoading || !visibleConnectionIds().length);
            $('#close-all-connections, #grid-connections .cmd-close-connection').prop('disabled', closingVisible);
        }
        $("#grid-connections").on('load.rs.jquery.bootgrid', function () {
            connectionsReady = false;
            $('#connection-visible-count').text('—');
            connectionsLoading = true;
            updateConnectionActions();
        }).UIBootgrid({
            'search': '/api/mihomo/dashboard/connections',
            'options': {
                'rowSelect': false,
                'multiSelect': false,
                'responseHandler': function (response) {
                    connectionsReady = !!(response && response.ready === true && Array.isArray(response.rows));
                    return response;
                },
                'requestHandler': function (request) {
                    request.connectionScope = $('#connection-search-scope').val();
                    return request;
                },
                'formatters': {
                    'addressformatter': connectionAddressCell,
                    'detailsformatter': function (column, row) {
                        const button = MihomoUI.element(document, 'button', {type: 'button', class: 'btn btn-xs btn-default cmd-connection-details',
                            'data-details': JSON.stringify({host: row.host, source: row.source, destination: row.destination,
                                network: row.network, type: row.type, rule: row.rule, rulePayload: row.rulePayload, chain: row.chain}),
                            'aria-label': {{ lang._('Connection details') | json_encode }}, title: {{ lang._('Connection details') | json_encode }}});
                        button.appendChild(MihomoUI.element(document, 'i', {class: 'fa fa-info-circle fa-fw', 'aria-hidden': 'true'}));
                        return button.outerHTML;
                    },
                    'processformatter': function (column, row) {
                        const name = MihomoUI.decodeApiText(row.process || '');
                        const path = MihomoUI.decodeApiText(row.processPath || '');
                        return MihomoUI.element(document, 'span', {title: path}, name || path || '—').outerHTML;
                    },
                    'bytesformatter': function (column, row) {
                        return fmtBytes(row[column.id]);
                    },
                    'timeformatter': function (column, row) {
                        if (!row.start) {
                            return '';
                        }
                        const started = new Date(row.start);
                        const seconds = Math.max(Math.round((Date.now() - started.getTime()) / 1000), 0);
                        let human = seconds + 's';
                        if (seconds >= 3600) {
                            human = Math.floor(seconds / 3600) + 'h' + Math.floor((seconds % 3600) / 60) + 'm';
                        } else if (seconds >= 60) {
                            human = Math.floor(seconds / 60) + 'm' + (seconds % 60) + 's';
                        }
                        return MihomoUI.element(document, 'span', {'data-toggle': 'tooltip', title: started.toLocaleString()}, human).outerHTML;
                    },
                    'closeformatter': function (column, row) {
                        const button = MihomoUI.element(document, 'button', {type: 'button', class: 'btn btn-xs btn-default cmd-close-connection',
                            'data-id': MihomoUI.decodeApiText(row.id), 'aria-label': {{ lang._('Close connection') | json_encode }}, title: {{ lang._('Close connection') | json_encode }}});
                        button.appendChild(MihomoUI.element(document, 'i', {class: 'fa fa-times fa-fw', 'aria-hidden': 'true'}));
                        return button.outerHTML;
                    }
                }
            }
        }).on('loaded.rs.jquery.bootgrid', function () {
            $('#connection-visible-count').text(connectionsReady
                ? fmtCount($('#grid-connections').bootgrid('getCurrentRows').length)
                : {{ lang._('Unavailable') | json_encode }});
            connectionsLoading = false;
            updateConnectionActions();
            $('[data-toggle="tooltip"]').tooltip({ 'container': 'body' });
            $('.cmd-connection-details').off('click').on('click', function () {
                showConnectionDetails(JSON.parse($(this).attr('data-details')));
            });
            $('.cmd-close-connection').off('click').on('click', function () {
                closeConnections($(this).attr('data-id'));
            });
        });

        $('#connection-search-scope').change(function () {
            $('#grid-connections').bootgrid('reload');
        });

        function closeConnections(id) {
            if (closingVisible) { return; }
            ajaxCall('/api/mihomo/dashboard/close_connection', {id: id}, function (data, status) {
                if (status === 'success' && data && data.status === 'ok') {
                    $('#dashboard-action-state').empty();
                    $('#grid-connections').bootgrid('reload'); overviewPoller.refresh();
                } else { actionFailed(data); }
            });
        }
        $('#close-all-connections').click(function () { closeConnections(''); });
        $('#close-visible-connections').click(function () {
            if (closingVisible || connectionsLoading) { return; }
            // Capture exactly the rendered page before opening the confirmation.
            // Later searches, page changes and arrivals cannot expand this batch.
            const ids = visibleConnectionIds();
            if (!ids.length) { return; }
            closingVisible = true;
            updateConnectionActions();
            BootstrapDialog.confirm({
                type: BootstrapDialog.TYPE_WARNING,
                title: {{ lang._('Close visible connections?') | json_encode }},
                message: {{ lang._('Close %s connections shown on this page? Hidden rows, other pages and new connections are excluded. Applications may reconnect.') | json_encode }}.replace('%s', ids.length),
                callback: function (confirmed) {
                    if (!confirmed) {
                        closingVisible = false;
                        updateConnectionActions();
                        return;
                    }
                    const progress = function (state) {
                        $('#close-visible-state').text({{ lang._('Close requests completed: %s; failed or unconfirmed: %s.') | json_encode }}
                            .replace('%s', state.completed + '/' + ids.length).replace('%s', state.failed));
                    };
                    progress({completed: 0, failed: 0});
                    MihomoUI.runLimited(ids, 3, function (id, done) {
                        ajaxCall('/api/mihomo/dashboard/close_connection', {id: id}, function (data, status) {
                            done(status === 'success' && data && data.status === 'ok');
                        });
                    }, progress, function () {
                        closingVisible = false;
                        $('#grid-connections').bootgrid('reload');
                        updateConnectionActions();
                        overviewPoller.refresh();
                    });
                }
            });
        });

        /* ------------------------------------------------------------------ *
         * 流量图 + 轮询
         * ------------------------------------------------------------------ */
        gTrafficChart = new Chart($('#traffic-chart')[0].getContext('2d'), {
            'type': 'line',
            'data': {
                'labels': [],
                'datasets': [
                    {
                        'label': ({{ lang._('Download') | json_encode }}),
                        'data': [],
                        'borderColor': 'currentColor',
                        'backgroundColor': 'transparent',
                        'borderWidth': 2,
                        'pointRadius': 0,
                        'fill': false, 'spanGaps': false
                    },
                    {
                        'label': ({{ lang._('Upload') | json_encode }}),
                        'data': [],
                        'borderColor': 'currentColor',
                        'backgroundColor': 'transparent',
                        'borderWidth': 2,
                        'pointRadius': 0,
                        'fill': false, 'spanGaps': false
                    }
                ]
            },
            'options': {
                'responsive': true,
                'maintainAspectRatio': false,
                'animation': false,
                'elements': { 'line': { 'tension': 0.3 } },
                'scales': {
                    'y': {
                        'beginAtZero': true,
                        'ticks': {
                            'callback': function (value) {
                                return fmtBytes(value) + '/s';
                            }
                        }
                    },
                    'x': { 'ticks': { 'maxTicksLimit': 8 } }
                },
                'plugins': { 'legend': { 'display': true } }
            }
        });

        function updateChartTheme() {
            const colors = MihomoUI.theme(document.getElementById('traffic-panel'));
            gTrafficChart.data.datasets[0].borderColor = colors.down;
            gTrafficChart.data.datasets[1].borderColor = colors.up;
            gTrafficChart.data.datasets[1].borderDash = [5, 3];
            gTrafficChart.options.color = colors.text;
            gTrafficChart.options.scales.x.ticks.color = colors.text;
            gTrafficChart.options.scales.y.ticks.color = colors.text;
            gTrafficChart.options.scales.x.grid = {color: colors.grid};
            gTrafficChart.options.scales.y.grid = {color: colors.grid};
            gTrafficChart.options.plugins.legend.labels = {color: colors.text};
            gTrafficChart.update('none');
        }
        updateChartTheme();
        new MutationObserver(updateChartTheme).observe(document.documentElement, {attributes: true, attributeFilter: ['class', 'style', 'data-theme']});
        new MutationObserver(updateChartTheme).observe(document.body, {attributes: true, attributeFilter: ['class', 'style', 'data-theme']});
        new MutationObserver(updateChartTheme).observe(document.head, {childList: true, subtree: true, attributes: true, attributeFilter: ['href']});
        document.addEventListener('load', function (event) { if (event.target.tagName === 'LINK') { updateChartTheme(); } }, true);
        window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', updateChartTheme);

        const overviewPoller = new MihomoUI.Poller(loadOverview, 2000);
        $('#overview-pause').click(function () {
            const paused = !overviewPoller.paused;
            // Even a brief pause must not average traffic across the missing samples.
            trafficHistory.add(Date.now(), null, null, false);
            if (!paused) { lastMetadata = 0; }
            overviewPoller.setPaused(paused);
            $(this).text(paused ? {{ lang._('Resume statistics') | json_encode }} : {{ lang._('Pause statistics') | json_encode }});
            $('#overview-polling-state').text(paused
                ? {{ lang._('Statistics paused.') | json_encode }}
                : '');
        });
        const groupsPoller = new MihomoUI.Poller(loadGroups, 15000);
        const servicePoller = new MihomoUI.Poller(loadServiceState, 30000);
        const pollers = [overviewPoller, groupsPoller, servicePoller];
        pollers.forEach(poller => poller.refresh());
        document.addEventListener('visibilitychange', function () {
            if (document.hidden && autoTestAttempted) { autoTestCancelled = true; }
            if (document.hidden) { trafficHistory.add(Date.now(), null, null, false); }
            else { lastMetadata = 0; }
            pollers.forEach(poller => poller.visibilityChanged());
        });
        window.addEventListener('pagehide', function () {
            autoTestCancelled = true;
            pollers.forEach(poller => poller.stop());
        });
    });
</script>

<style id="mihomo-compact-style">
    /* Only the opt-in layout overrides the existing inline dimensions. */
    #mihomo-overview.mihomo-compact .mihomo-metrics .content-box {
        padding: 8px 12px !important;
        min-height: 72px !important;
        margin-bottom: 8px !important;
    }
    #mihomo-overview.mihomo-compact #traffic-chart-container { height: 140px !important; }
    #mihomo-overview.mihomo-compact #proxy-groups > .row { display: flex; flex-wrap: wrap; }
    #mihomo-overview.mihomo-compact #proxy-groups > .row::before,
    #mihomo-overview.mihomo-compact #proxy-groups > .row::after { content: none; }
    #mihomo-overview.mihomo-compact #proxy-groups > .row > div {
        width: 100%;
        min-width: 0;
        margin-bottom: 8px !important;
    }
    #mihomo-overview.mihomo-compact #proxy-groups .content-box:has(> ul[data-group]:not([hidden])) { height: 220px !important; }
    #mihomo-overview.mihomo-compact #proxy-groups .content-box > div {
        padding: 6px 10px !important;
        overflow-wrap: anywhere;
    }
    #mihomo-overview.mihomo-compact #proxy-groups .list-group-item { padding: 4px 10px !important; }
    #mihomo-overview.mihomo-compact #proxy-groups button { min-height: 24px; min-width: 24px; }
    @media (min-width: 768px) {
        #mihomo-overview.mihomo-compact .mihomo-metrics > div { width: 25%; }
    }
    @media (min-width: 992px) {
        #mihomo-overview.mihomo-compact #proxy-groups > .row > div { width: 50%; }
    }
    @media (min-width: 1200px) {
        #mihomo-overview.mihomo-compact #proxy-groups > .row > div { width: 33.333333%; }
    }
</style>


<div id="mihomo-overview">
<div class="row">
    <section class="col-xs-12">
        <div class="checkbox">
            <label for="compact-overview" title="{{ lang._('Browser-only layout preference. Turn off to forget it.') }}">
                <input type="checkbox" id="compact-overview" aria-controls="mihomo-overview">
                {{ lang._('Compact view') }}
            </label>
        </div>
        <div id="mihomo-service-state"></div>
        <p id="dashboard-action-state" class="text-danger" role="alert"></p>
        <button type="button" class="btn btn-default btn-sm" id="overview-pause" aria-describedby="overview-polling-state">{{ lang._('Pause statistics') }}</button>
        <p id="overview-polling-state" class="text-muted" role="status" aria-live="polite"></p>
    </section>
</div>


<div class="row mihomo-metrics">
    <div class="col-sm-6 col-lg-3"><div class="content-box" style="padding:16px; min-height:100px; margin-bottom:15px;">
        <div class="text-muted">{{ lang._('Active Connections') }}</div>
        <div id="stat-connections" style="font-size:22px; font-variant-numeric:tabular-nums; overflow-wrap:anywhere;">—</div>
    </div></div>
    <div class="col-sm-6 col-lg-3"><div class="content-box" style="padding:16px; min-height:100px; margin-bottom:15px;">
        <div class="text-muted"><span title="{{ lang._('Download rate') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'down']) }}<span class="sr-only">{{ lang._('Download rate') }}</span></span></div>
        <div id="stat-rate-down" style="font-size:22px; font-variant-numeric:tabular-nums; overflow-wrap:anywhere;">—</div>
    </div></div>
    <div class="col-sm-6 col-lg-3"><div class="content-box" style="padding:16px; min-height:100px; margin-bottom:15px;">
        <div class="text-muted"><span title="{{ lang._('Upload rate') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'up']) }}<span class="sr-only">{{ lang._('Upload rate') }}</span></span></div>
        <div id="stat-rate-up" style="font-size:22px; font-variant-numeric:tabular-nums; overflow-wrap:anywhere;">—</div>
    </div></div>
    <div class="col-sm-6 col-lg-3"><div class="content-box" style="padding:16px; min-height:100px; margin-bottom:15px;">
        <div class="text-muted">{{ lang._('Process memory (RSS)') }}</div>
        <div id="stat-memory" style="font-size:22px; font-variant-numeric:tabular-nums; overflow-wrap:anywhere;">—</div>
    </div></div>
</div>
<div class="row"><section class="col-xs-12"><div class="content-box" style="padding:10px 14px; display:flex; flex-wrap:wrap; gap:12px 24px; margin-bottom:15px;">
    <span><span title="{{ lang._('Downloaded') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'down']) }}<span class="sr-only">{{ lang._('Downloaded') }}</span></span> <span id="stat-download">—</span></span>
    <span><span title="{{ lang._('Uploaded') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'up']) }}<span class="sr-only">{{ lang._('Uploaded') }}</span></span> <span id="stat-upload">—</span></span>
    <span id="traffic-totals-note" class="text-muted" role="status">{{ lang._('Core totals') }}</span>
    <span>{{ lang._('Core version') }}: <span id="mihomo-version">—</span></span>
    <span title="{{ lang._('Verified core process age in hours:minutes:seconds, sampled every 30 seconds. Hours may exceed 24.') }}">{{ lang._('Core uptime') }}: <span id="stat-uptime">—</span></span>
    <span title="{{ lang._('Recorded after a verified service start or restart during this boot. Failed starts and file saves do not change it. External controller reloads are not tracked.') }}">{{ lang._('Last successful start / reload') }}: <span id="stat-last-reload">—</span></span>
    <span title="{{ lang._('Runtime top-level rules; rule-provider contents are not expanded. Refreshed every 30 seconds while this page is visible.') }}">{{ lang._('Loaded routing rules') }}: <span id="stat-rules">—</span></span>
    <details>
        <summary class="btn btn-default btn-sm mihomo-disclosure"><i class="fa fa-chevron-right" aria-hidden="true"></i> {{ lang._('Counter options') }}</summary>
        <div style="display:flex; flex-wrap:wrap; align-items:center; gap:8px; margin-top:6px;">
            <button type="button" id="reset-traffic-totals" class="btn btn-xs btn-default" disabled title="{{ lang._('Reset displayed totals from the latest sample. Reloading restores core totals.') }}">{{ lang._('Reset displayed totals') }}</button>
            <button type="button" id="restore-traffic-totals" class="btn btn-xs btn-default" disabled>{{ lang._('Show core totals') }}</button>
            <label for="traffic-totals-bytes" style="font-weight:normal; margin:0;">
                <input type="checkbox" id="traffic-totals-bytes"> {{ lang._('Show totals in bytes') }}
            </label>
        </div>
    </details>
</div></section></div>

<div class="row">
    <section class="col-xs-12">
        <div class="content-box" id="traffic-panel">
            <div class="mihomo-section-head">
                <h4>{{ lang._('Traffic') }}</h4>
                <span style="margin-left:auto; display:flex; flex-wrap:wrap; align-items:center; gap:8px;">
                    <label for="traffic-range" class="sr-only">{{ lang._('Time range') }}</label>
                    <select id="traffic-range" class="form-control" style="width:auto;">
                        <option value="60">{{ lang._('Last minute') }}</option>
                        <option value="300">{{ lang._('Last 5 minutes') }}</option>
                        <option value="900">{{ lang._('Last 15 minutes') }}</option>
                        <option value="3600">{{ lang._('Last hour') }}</option>
                    </select>
                    <label for="mode-select" style="font-weight: normal;">{{ lang._('Mode') }}:</label>
                    <select id="mode-select" aria-describedby="mode-hint" class="form-control" style="width: auto; display: inline-block; height: 28px; padding: 2px 6px;">
                        <option value="">{{ lang._('…') }}</option>
                        <option value="rule">{{ lang._('Rule-based') }}</option>
                        <option value="global">{{ lang._('Global') }}</option>
                        <option value="direct">{{ lang._('Direct') }}</option>
                    </select>
                </span>
            </div>
            <div style="padding: 12px;">
                <div id="traffic-chart-container" style="height: 200px;">
                    <canvas id="traffic-chart" role="img" aria-label="{{ lang._('Download and upload rates') }}"></canvas>
                </div>
                <p class="text-muted" id="traffic-history-note" role="status"></p>
                <details>
                    <summary title="{{ lang._('Chart help') }}" aria-label="{{ lang._('Chart help') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</summary>
                    <p id="mode-hint" class="text-muted" role="status"></p>
                    <p class="text-muted">{{ lang._('History is collected while this page is open. Gaps indicate missing samples.') }}</p>
                </details>
            </div>
        </div>
    </section>
</div>

<div class="row"><section class="col-xs-12">{{ partial('OPNsense/Mihomo/network_status', ['network_id':'overview-network']) }}</section></div>

<div class="row">
    <section class="col-xs-12">
        <div class="content-box" style="padding:12px 14px;">
            <h4>{{ lang._('Client traffic') }}</h4>
            <details>
                <summary title="{{ lang._('Details') }}" aria-label="{{ lang._('Details') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</summary>
                <p class="text-muted">{{ lang._('Top 10 source IPs by bytes transferred on currently active connections. Closed connections are excluded; this is not a usage history.') }}</p>
            </details>
            <div class="table-responsive" id="client-traffic">
                <p class="text-muted">{{ lang._('Loading …') }}</p>
            </div>
        </div>
    </section>
</div>

<div class="row">
    <section class="col-xs-12">
        <div class="content-box mihomo-proxy-panel">
            <div class="mihomo-section-head">
                <h3>{{ lang._('Proxy Groups') }}</h3>
                <dl class="mihomo-health" id="proxy-health-summary" aria-label="{{ lang._('Proxy latency summary') }}">
                    <div><dt>{{ lang._('Responding') }}</dt><dd id="proxy-health-responding">—</dd></div>
                    <div><dt>{{ lang._('No positive result') }}</dt><dd id="proxy-health-noPositive">—</dd></div>
                    <div><dt>{{ lang._('Untested or unknown') }}</dt><dd id="proxy-health-unknown">—</dd></div>
                </dl>
            </div>
            <p id="proxy-health-state" class="text-muted" role="status">{{ lang._('Loading …') }}</p>
            <ul class="nav nav-tabs" role="tablist" aria-label="{{ lang._('Proxy Groups') }}">
                <li role="presentation" class="active"><a id="proxy-list-tab" href="#proxy-list" role="tab" aria-controls="proxy-list" data-toggle="tab"><i class="fa fa-list fa-fw" aria-hidden="true"></i> {{ lang._('Nodes') }}</a></li>
                <li role="presentation"><a id="proxy-latency-tab" href="#proxy-latency" role="tab" aria-controls="proxy-latency" data-toggle="tab"><i class="fa fa-bolt fa-fw" aria-hidden="true"></i> {{ lang._('Latency tests') }}</a></li>
                <li role="presentation"><a id="proxy-snapshots-tab" href="#proxy-snapshots" role="tab" aria-controls="proxy-snapshots" data-toggle="tab"><i class="fa fa-history fa-fw" aria-hidden="true"></i> {{ lang._('Snapshots') }}</a></li>
                <li role="presentation"><a id="proxy-display-tab" href="#proxy-display" role="tab" aria-controls="proxy-display" data-toggle="tab"><i class="fa fa-sliders fa-fw" aria-hidden="true"></i> {{ lang._('Proxy display options') }}</a></li>
            </ul>
            <p id="proxy-test-state" class="text-muted" role="status" style="padding:0 12px;"></p>
            <p id="proxy-autoswitch-state" class="text-muted" role="status" style="padding:0 12px;"></p>
            <p id="proxy-favorites-state" class="text-muted" role="status" style="padding:0 12px;"></p>
            <p id="proxy-copy-state" class="text-muted" role="status" style="padding:0 12px;"></p>
            <div class="tab-content">
                <div id="proxy-list" class="tab-pane active" role="tabpanel" aria-labelledby="proxy-list-tab">
                    <div class="mihomo-controls">
                        <div class="input-group mihomo-search">
                            <label for="proxy-filter" class="sr-only">{{ lang._('Filter proxy names') }}</label>
                            <input type="search" id="proxy-filter" class="form-control" placeholder="{{ lang._('Filter proxy names') }}" aria-controls="proxy-groups" autocomplete="off">
                            <span class="input-group-btn">
                                <button type="button" id="proxy-filter-clear" class="btn btn-default" title="{{ lang._('Clear filter') }}" aria-label="{{ lang._('Clear filter') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'close']) }}</button>
                            </span>
                        </div>
                        <label for="proxy-node-order" class="sr-only">{{ lang._('Node order') }}</label>
                        <select id="proxy-node-order" class="form-control" style="width:auto;">
                            <option value="config">{{ lang._('Configuration order') }}</option>
                            <option value="name-asc">{{ lang._('Name (A–Z)') }}</option>
                            <option value="name-desc">{{ lang._('Name (Z–A)') }}</option>
                            <option value="delay-asc">{{ lang._('Last delay: fastest first') }}</option>
                            <option value="delay-desc">{{ lang._('Last delay: slowest first') }}</option>
                        </select>
                        <button type="button" id="test-all-groups" class="btn btn-sm btn-default" disabled title="{{ lang._('Test all nodes in every displayed group, including collapsed groups') }}">
                            <i class="fa fa-bolt" aria-hidden="true"></i> {{ lang._('Test all groups') }}
                        </button>
                        <button type="button" id="stop-proxy-tests" class="btn btn-sm btn-default" aria-describedby="proxy-test-state" disabled>{{ lang._('Stop tests') }}</button>
                    </div>
                    <span id="proxy-filter-state" class="text-muted" role="status"></span>
                    <div id="proxy-copy-fallback" hidden style="padding:0 12px 12px;">
                        <label for="proxy-copy-text">{{ lang._('Text to copy') }}</label>
                        <textarea id="proxy-copy-text" class="form-control" rows="3" readonly spellcheck="false"></textarea>
                        <button id="proxy-copy-dismiss" type="button" class="btn btn-xs btn-default" title="{{ lang._('Dismiss') }}" aria-label="{{ lang._('Dismiss') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'close']) }}</button>
                    </div>
                    <form id="proxy-note-editor" hidden style="padding:0 12px;">
                        <label for="proxy-note-text">{{ lang._('Local proxy note') }}: <span id="proxy-note-name" style="overflow-wrap:anywhere;"></span></label>
                        <input id="proxy-note-text" type="text" maxlength="160" class="form-control" aria-describedby="proxy-note-help" autocomplete="off">
                        <p id="proxy-note-help" class="text-muted">{{ lang._('Up to 160 characters. Save an empty note to remove it. Notes stay in this browser and are shared by exact proxy name across groups.') }}</p>
                        <button type="submit" class="btn btn-primary">{{ lang._('Save note') }}</button>
                        <button type="button" id="proxy-note-cancel" class="btn btn-default">{{ lang._('Cancel') }}</button>
                    </form>
                    <p id="proxy-note-state" class="text-muted" role="status" style="padding:0 12px;"></p>
                    <div id="proxy-groups" tabindex="-1">
                        <div class="text-muted">{{ lang._('Loading …') }}</div>
                    </div>
                </div>
                <div id="proxy-latency" class="tab-pane" role="tabpanel" aria-labelledby="proxy-latency-tab">
                    <h4>{{ lang._('Experimental options') }}</h4>
                    <div class="form-group">
                        <div class="mihomo-option">
                            <div class="checkbox"><label><input type="checkbox" id="auto-test-latency" aria-describedby="auto-test-help"> {{ lang._('Test latency on page load') }}</label></div>
                            <button type="button" class="btn btn-link btn-sm" data-toggle="collapse" data-target="#auto-test-help" aria-controls="auto-test-help" aria-expanded="false" title="{{ lang._('Details') }}" aria-label="{{ lang._('Test latency on page load') }} · {{ lang._('Details') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</button>
                        </div>
                        <p id="auto-test-help" class="collapse text-muted">{{ lang._('Off by default. Remembered for this tab. Tests each proxy once per visit, up to three at a time. Sends probe traffic; disabling or hiding the page stops queued tests. In-flight tests finish.') }}</p>
                    </div>
                    <div class="form-group">
                        <div class="mihomo-option">
                            <div class="checkbox"><label><input type="checkbox" id="proxy-autoswitch" aria-describedby="auto-switch-help"> {{ lang._('Select fastest after a group test') }}</label></div>
                            <button type="button" class="btn btn-link btn-sm" data-toggle="collapse" data-target="#auto-switch-help" aria-controls="auto-switch-help" aria-expanded="false" title="{{ lang._('Details') }}" aria-label="{{ lang._('Select fastest after a group test') }} · {{ lang._('Details') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</button>
                        </div>
                        <p id="auto-switch-help" class="collapse text-muted">{{ lang._('Off by default; enabled only for this page visit. Applies to Selector groups and fresh group tests. Direct, reject and nested groups are excluded. A submitted switch cannot be cancelled.') }}</p>
                    </div>
                </div>
                <div id="proxy-snapshots" class="tab-pane" role="tabpanel" aria-labelledby="proxy-snapshots-tab">
                    <div class="form-group">
                        <label for="proxy-snapshot-name">{{ lang._('Snapshot name') }}</label>
                        <div class="mihomo-controls">
                            <input id="proxy-snapshot-name" type="text" maxlength="80" class="form-control" />
                            <button id="proxy-snapshot-save" type="button" class="btn btn-default">{{ lang._('Save snapshot') }}</button>
                        </div>
                    </div>
                    <div class="form-group">
                        <label for="proxy-snapshot-list">{{ lang._('Saved snapshots') }}</label>
                        <div class="mihomo-controls">
                            <select id="proxy-snapshot-list" class="form-control"></select>
                            <button id="proxy-snapshot-restore" type="button" class="btn btn-default">{{ lang._('Restore snapshot') }}</button>
                            <button id="proxy-snapshot-delete" type="button" class="btn btn-default">{{ lang._('Delete snapshot') }}</button>
                        </div>
                    </div>
                    <p id="proxy-snapshot-state" role="status" style="white-space:pre-wrap;overflow-wrap:anywhere;"></p>
                    <button type="button" id="export-selections" class="btn btn-xs btn-default" title="{{ lang._('Export selections (JSON)') }}" aria-label="{{ lang._('Export selections (JSON)') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'download']) }}</button>
                    <button type="button" class="btn btn-link btn-sm" data-toggle="collapse" data-target="#snapshot-help" aria-controls="snapshot-help" aria-expanded="false" title="{{ lang._('Details') }}" aria-label="{{ lang._('Saved snapshots') }} · {{ lang._('Details') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</button>
                    <p id="snapshot-help" class="collapse text-muted">{{ lang._('Save manual Selector groups as named snapshots (up to 20). Stored only in this browser for this firewall address. Restore checks availability before changing live selections; configuration files and automatic groups are not saved.') }}</p>
                    <p id="selection-export-state" class="text-muted" role="status" style="padding:0 12px;"></p>
                    <div id="selection-export-panel" hidden style="padding:0 12px 12px;">
                        <label for="selection-export-text">{{ lang._('Group selections (JSON)') }}</label>
                        <p id="selection-export-help" class="text-muted">{{ lang._('Includes all reported groups. Automatic selections may change; null means no single selection was reported. Group and node names are included.') }}</p>
                        <textarea id="selection-export-text" class="form-control" rows="10" readonly spellcheck="false" aria-describedby="selection-export-help"></textarea>
                        <button type="button" id="selection-export-dismiss" class="btn btn-xs btn-default" title="{{ lang._('Dismiss') }}" aria-label="{{ lang._('Dismiss') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'close']) }}</button>
                    </div>
                </div>
                <div id="proxy-display" class="tab-pane" role="tabpanel" aria-labelledby="proxy-display-tab">
                    <div class="mihomo-controls">
                        <div class="checkbox"><label><input type="checkbox" id="proxy-show-hidden" aria-controls="proxy-groups"> {{ lang._('Show hidden proxies') }} (<span id="proxy-hidden-count">0</span>)</label></div>
                        <button type="button" id="proxy-restore-all" class="btn btn-xs btn-default" disabled>{{ lang._('Restore all proxies') }}</button>
                        <button type="button" class="btn btn-link btn-sm" data-toggle="collapse" data-target="#proxy-display-help" aria-controls="proxy-display-help" aria-expanded="false" title="{{ lang._('Details') }}" aria-label="{{ lang._('Proxy display options') }} · {{ lang._('Details') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</button>
                    </div>
                    <div class="collapse" id="proxy-display-help">
                        <p class="text-muted">{{ lang._('Stars pin favorites in this browser. Hidden nodes and sorting reset on reload.') }}</p>
                        <p class="text-muted">{{ lang._('Latency shows the last test. Filtering and hiding nodes do not change group tests or routing.') }}</p>
                        <p class="text-muted">{{ lang._('Recent latency: up to 10 controller tests, oldest first. Each chart has its own scale; crosses mark timeouts. Hover for values. No extra tests are run.') }}</p>
                        <p class="text-muted">{{ lang._('Resume automatic selection clears a manual override in a URLTest or Fallback group and returns control to its configured policy.') }}</p>
                    </div>
                </div>
            </div>
        </div>
    </section>
</div>

<div class="row">
    <section class="col-xs-12">
        <div class="content-box">
            <div class="mihomo-section-head">
                <h4>{{ lang._('Active Connections') }}</h4>
                <span class="text-muted" role="status">{{ lang._('Visible connections') }}: <span id="connection-visible-count">—</span></span>
                <span class="pull-right">
                    <button type="button" id="close-visible-connections" class="btn btn-xs btn-default" disabled>
                        <i class="fa fa-times fa-fw"></i> {{ lang._('Close visible') }}
                    </button>
                    <button type="button" id="close-all-connections" class="btn btn-xs btn-default">
                        <i class="fa fa-times-circle fa-fw"></i> {{ lang._('Close all') }}
                    </button>
                </span>
            </div>
            <div style="padding: 12px;">
                <div class="form-inline">
                    <label for="connection-search-scope">{{ lang._('Search connections in') }}</label>
                    <select id="connection-search-scope" class="form-control" aria-describedby="connection-search-help">
                        <option value="all" selected>{{ lang._('All fields') }}</option>
                        <option value="address">{{ lang._('Address') }}</option>
                        <option value="host">{{ lang._('Host') }}</option>
                        <option value="process">{{ lang._('Process') }}</option>
                    </select>
                </div>
                <details>
                    <summary title="{{ lang._('Filter help') }}" aria-label="{{ lang._('Filter help') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</summary>
                    <p id="connection-search-help" class="help-block">{{ lang._('Use the table search box. Address matches source or destination IP and port; Host includes sniffed names; Process matches name or path when reported by Mihomo. Close all still closes every connection.') }}</p>
                </details>
                <div id="close-visible-state" class="text-muted" role="status" aria-live="polite"></div>
                <div class="table-responsive">
                <table id="grid-connections" class="table table-condensed table-hover table-striped table-responsive" data-editDialog="">
                    <thead>
                        <tr>
                            <th data-column-id="host" data-type="string" data-formatter="addressformatter">{{ lang._('Host') }}</th>
                            <th data-column-id="source" data-width="11em" data-type="string" data-formatter="addressformatter">{{ lang._('Source') }}</th>
                            <th data-column-id="process" data-type="string" data-formatter="processformatter">{{ lang._('Process') }}</th>
                            <th data-column-id="network" data-width="5em" data-type="string">{{ lang._('Network') }}</th>
                            <th data-column-id="type" data-width="5em" data-type="string">{{ lang._('Type') }}</th>
                            <th data-column-id="rule" data-width="10em" data-type="string">{{ lang._('Rule') }}</th>
                            <th data-column-id="chain" data-type="string">{{ lang._('Chain') }}</th>
                            <th data-column-id="download" data-width="7em" data-type="string" data-formatter="bytesformatter">{{ lang._('Download') }}</th>
                            <th data-column-id="upload" data-width="7em" data-type="string" data-formatter="bytesformatter">{{ lang._('Upload') }}</th>
                            <th data-column-id="start" data-width="7em" data-type="string" data-formatter="timeformatter">{{ lang._('Age') }}</th>
                            <th data-column-id="id" data-type="string" data-identifier="true" data-visible="false">{{ lang._('ID') }}</th>
                            <th data-column-id="details" data-width="4em" data-formatter="detailsformatter" data-sortable="false">{{ lang._('Details') }}</th>
                            <th data-column-id="commands" data-width="4em" data-formatter="closeformatter" data-sortable="false">{{ lang._('Close') }}</th>
                        </tr>
                    </thead>
                    <tbody>
                    </tbody>
                    <tfoot>
                    </tfoot>
                </table>
                </div>
                <p id="connection-copy-state" class="text-muted" role="status"></p>
                <div id="connection-copy-manual" hidden>
                    <label for="connection-copy-value">{{ lang._('IP address to copy') }}</label>
                    <input id="connection-copy-value" type="text" class="form-control" readonly>
                    <button id="connection-copy-dismiss" type="button" class="btn btn-xs btn-default" title="{{ lang._('Dismiss') }}" aria-label="{{ lang._('Dismiss') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'close']) }}</button>
                </div>
            </div>
        </div>
    </section>
</div>
</div>
