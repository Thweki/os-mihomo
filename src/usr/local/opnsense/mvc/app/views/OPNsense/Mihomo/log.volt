{#
 # os-mihomo 二次开发 —— 日志
 #
 # 日志文件由 root 拥有，读取统一走 configd，因此不需要放宽任何文件权限。
 #
 # Copyright (C) 2026  os-mihomo contributors
 # All rights reserved.
 # 详见 models/OPNsense/Mihomo/Config.php 头部的 BSD 许可条款。
 #}
{% set lang = mihomoLang %}
{{ partial('OPNsense/Mihomo/layout_style') }}
<script src="{{ cache_safe('/js/mihomo/ui.js') }}"></script>


<script>
    $(document).ready(function () {
        let allLines = [], pending = false, queued = false, queuedScroll = false;
        let lastContent = null;
        function withoutTimestamp(line) {
            // Only known leading core/subscription timestamps; never strip dates in messages.
            return line.replace(/^(?:time="\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})"|\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\])[ \t]+/, '');
        }
        function renderLog() {
            const query = $('#log-filter').val();
            const context = Number($('#log-context').val());
            const level = $('#log-level').val();
            const result = MihomoUI.filterLogLines(allLines, query, context,
                line => level === 'all' || MihomoUI.logLevel(line) === level);
            const lines = result.lines;
            const visible = $('#log-hide-timestamps').prop('checked') ? lines.map(withoutTimestamp) : lines;
            const content = visible.join('\n');
            $('#log-viewer').val(content);
            $('#download-filteredAct').prop('disabled', !content);
            $('#log-match-state').text(!allLines.length ? {{ lang._('No log entries yet.') | json_encode }}
                : !lines.length ? {{ lang._('No matching log entries.') | json_encode }} : query && (context === 2 || context === 5)
                    ? {{ lang._('Matching lines') | json_encode }} + ': ' + result.matches + ' / ' + allLines.length
                        + ' · ' + {{ lang._('Shown lines') | json_encode }} + ': ' + lines.length
                    : String(lines.length) + ' / ' + String(allLines.length));
        }
        $('#log-filter').on('input', renderLog);
        $('#log-context').change(renderLog);
        $('#log-level').change(renderLog);
        $('#log-wrap').prop('checked', true).on('change', function () {
            const $viewer = $('#log-viewer');
            const atBottom = $viewer[0].scrollHeight - $viewer.scrollTop() - $viewer.outerHeight() < 40;
            const wrap = $('#log-wrap').prop('checked');
            // Change presentation only: retain the text, selection and logical line counts.
            $viewer.prop('wrap', wrap ? 'soft' : 'off').css({
                'white-space': wrap ? 'pre-wrap' : 'pre',
                'overflow-wrap': wrap ? 'anywhere' : 'normal'
            });
            if (atBottom) {
                $viewer.scrollTop($viewer[0].scrollHeight);
            }
        });
        $('#log-hide-timestamps').change(function () {
            const top = $('#log-viewer').scrollTop();
            renderLog();
            $('#log-viewer').scrollTop(top);
        });
        function refreshLogs(scroll) {
            if (pending) { queued = true; queuedScroll = queuedScroll || scroll; return; }
            pending = true;
            const key = $('#log-source').val();
            const count = $('#log-lines').val();
            ajaxGet('/api/mihomo/log/tail', { 'key': key, 'lines': count }, function (data, status) {
                pending = false;
                const stale = key !== $('#log-source').val() || count !== $('#log-lines').val();
                const refreshAgain = queued, nextScroll = queuedScroll;
                queued = false; queuedScroll = false;
                if (stale) {
                    refreshLogs(true);
                    return;
                }
                if (status !== 'success' || !data || data.status !== 'ok') {
                    $('#log-state').text({{ lang._('Could not read the log. Try refreshing.') | json_encode }});
                    if (refreshAgain) { refreshLogs(nextScroll); }
                    return;
                }
                $('#log-state').text({{ lang._('Last read') | json_encode }} + ' · ' + new Date().toLocaleTimeString());
                const $viewer = $('#log-viewer');
                // Compare before decoding/filtering; idle polls need no textarea or layout work.
                if (data.content !== lastContent) {
                    const content = MihomoUI.decodeApiText(data.content);
                    const atBottom = $viewer[0].scrollHeight - $viewer.scrollTop() - $viewer.outerHeight() < 40;
                    allLines = content ? content.replace(/\n$/, '').split('\n') : [];
                    renderLog();
                    lastContent = data.content;
                    scroll = scroll || atBottom;
                }
                if (scroll) {
                    $viewer.scrollTop($viewer[0].scrollHeight);
                }
                if (refreshAgain) { refreshLogs(nextScroll); }
            });
        }

        $('#log-source').change(function () {
            lastContent = null;
            allLines = []; renderLog();
            $('#log-state').text({{ lang._('Loading …') | json_encode }});
            refreshLogs(true);
        });
        $('#log-lines').change(function () { refreshLogs(true); });
        $('#refreshAct').click(function () { refreshLogs(true); });
        $('#download-filteredAct').click(function () {
            // The read-only projection is built from the redacted tail response.
            // Export exactly what is shown; do not refetch or decode a second time.
            const content = $('#log-viewer').val();
            const source = $('#log-source').val();
            if (!content || (source !== 'mihomo' && source !== 'subscription')) { return; }
            const blob = new Blob([content], {type: 'text/plain;charset=utf-8'});
            const link = document.createElement('a');
            const url = URL.createObjectURL(blob);
            link.href = url;
            link.download = source + '-filtered.log';
            try {
                link.click();
            } finally {
                // Let the browser start the download before releasing the blob.
                setTimeout(() => URL.revokeObjectURL(url), 1000);
            }
        });
        $('#downloadAct').click(function () {
            const key = $('#log-source').val();
            ajaxGet('/api/mihomo/log/tail', { 'key': key, 'lines': 5000 }, function (data, status) {
                if (status !== 'success' || !data || data.status !== 'ok') { $('#log-state').text({{ lang._('Read failed. The last result is retained.') | json_encode }}); return; }
                const blob = new Blob([MihomoUI.decodeApiText(data['content'])], { 'type': 'text/plain' });
                const link = document.createElement('a');
                link.href = URL.createObjectURL(blob);
                link.download = key + '.log';
                link.click();
                URL.revokeObjectURL(link.href);
            });
        });
        $('#clearAct').click(function () {
            BootstrapDialog.confirm({
                'type': BootstrapDialog.TYPE_WARNING,
                'title': ({{ lang._('Clear log?') | json_encode }}),
                'message': ({{ lang._('The selected log file will be emptied.') | json_encode }}),
                'callback': function (result) {
                    if (!result) {
                        return;
                    }
                    ajaxCall('/api/mihomo/log/clear', { 'key': $('#log-source').val() }, function () {
                        refreshLogs(true);
                    });
                }
            });
        });

        refreshLogs(true);
        setInterval(function () { if ($('#log-auto-refresh').prop('checked') && !document.hidden) { refreshLogs(false); } }, 5000);
    });
</script>

<div class="row">
    <section class="col-xs-12">
        <div class="content-box">
            <div style="padding:12px 14px; display:flex; flex-wrap:wrap; gap:10px; align-items:center;">
                <span style="display:flex; flex-wrap:wrap; gap:6px; max-width:100%;">
                    <select aria-label="{{ lang._('Log source') }}" id="log-source" class="form-control" style="width: auto; display: inline-block; height: 28px; padding: 2px 6px;">
                        <option value="mihomo">{{ lang._('Core log') }}</option>
                        <option value="subscription">{{ lang._('Subscription log') }}</option>
                    </select>
                    <select aria-label="{{ lang._('Lines') }}" id="log-lines" class="form-control" style="width: auto; display: inline-block; height: 28px; padding: 2px 6px;">
                        <option value="100">100</option>
                        <option value="300" selected="selected">300</option>
                        <option value="1000">1000</option>
                        <option value="3000">3000</option>
                    </select>
                    <button type="button" class="btn btn-xs btn-default" id="refreshAct" title="{{ lang._('Refresh') }}" aria-label="{{ lang._('Refresh') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'refresh']) }}</button>
                    <button type="button" class="btn btn-xs btn-default" id="downloadAct" title="{{ lang._('Download log') }}" aria-label="{{ lang._('Download log') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'download']) }}</button>
                    <button type="button" class="btn btn-xs btn-default" id="clearAct" title="{{ lang._('Clear Log') }}" aria-label="{{ lang._('Clear Log') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'trash']) }}</button>
                </span>
            </div>
            <div style="padding: 14px;">
                <div style="display:flex; flex-wrap:wrap; align-items:center; gap:12px; margin-bottom:12px;">
                    <label for="log-filter" class="sr-only">{{ lang._('Filter log') }}</label>
                    <input id="log-filter" type="search" class="form-control" style="flex:1 1 200px; width:auto; max-width:100%;" placeholder="{{ lang._('Filter log') }}" aria-describedby="log-search-help">
                    <button type="button" class="btn btn-xs btn-default" id="download-filteredAct" disabled title="{{ lang._('Download only the currently visible log lines') }}"><i class="fa fa-download fa-fw" aria-hidden="true"></i> {{ lang._('Download filtered log') }}</button>
                    <label for="log-context" class="sr-only">{{ lang._('Surrounding lines') }}</label>
                    <select id="log-context" class="form-control" style="width:auto;" aria-describedby="log-search-help">
                        <option value="0" selected="selected">{{ lang._('Matches only') }}</option>
                        <option value="2">{{ lang._('2 before and after') }}</option>
                        <option value="5">{{ lang._('5 before and after') }}</option>
                    </select>
                    <label for="log-level" class="sr-only">{{ lang._('Log severity') }}</label>
                    <select id="log-level" class="form-control" style="width:auto;" aria-describedby="log-level-help">
                        <option value="all" selected="selected">{{ lang._('All levels') }}</option>
                        <option value="debug">{{ lang._('Debug') }}</option>
                        <option value="info">{{ lang._('Info') }}</option>
                        <option value="warning">{{ lang._('Warning') }}</option>
                        <option value="error">{{ lang._('Error') }}</option>
                        <option value="fatal">{{ lang._('Fatal') }}</option>
                        <option value="panic">{{ lang._('Panic') }}</option>
                        <option value="unknown">{{ lang._('Unknown level') }}</option>
                    </select>

                    <span id="log-match-state" class="text-muted" role="status"></span>
                </div>
                <details>
                    <summary class="btn btn-default btn-sm mihomo-disclosure"><i class="fa fa-chevron-right" aria-hidden="true"></i> {{ lang._('Display options') }}</summary>
                    <div class="mihomo-controls">
                        <div class="checkbox"><label><input id="log-auto-refresh" type="checkbox" checked> {{ lang._('Auto refresh') }}</label></div>
                        <div class="checkbox"><label for="log-wrap"><input id="log-wrap" type="checkbox" aria-controls="log-viewer" checked> {{ lang._('Wrap lines') }}</label></div>
                        <div class="checkbox"><label><input id="log-hide-timestamps" type="checkbox"> {{ lang._('Hide timestamps') }}</label></div>
                    </div>
                </details>
                <details>
                    <summary title="{{ lang._('Filter help') }}" aria-label="{{ lang._('Filter help') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'help']) }}</summary>
                    <p id="log-search-help" class="text-muted">{{ lang._('Search is literal and case-insensitive. Context uses nearby loaded lines, respects severity, and shows overlapping lines only once.') }}</p>
                    <p id="log-level-help" class="text-muted">{{ lang._('Severity filters only loaded lines. Lines without a recognized level appear under Unknown level. Full log downloads include all levels.') }}</p>
                </details>
                <p id="log-state" class="text-muted" role="status"></p>
                <textarea aria-label="{{ lang._('Log contents') }}" id="log-viewer" class="form-control" rows="30" wrap="soft" readonly
                          style="width: 100%; max-width: 100%; font-family: Menlo, Monaco, Consolas, 'Courier New', monospace; font-size: 13px; white-space: pre-wrap; overflow-wrap: anywhere;"></textarea>
            </div>
        </div>
    </section>
</div>
