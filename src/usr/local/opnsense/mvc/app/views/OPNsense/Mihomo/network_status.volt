{% set lang = mihomoLang %}
<script>
$(document).ready(function () {
    const $root = $(document.getElementById({{ network_id | json_encode }}));
    let snapshot = null, dns = [], lastDns = 0, dnsPending = false;
    function text(value) { return MihomoUI.decodeApiText(value); }
    const copyTemplate = $root.find('.network-copy-template')[0];
    function render() {
        if (!snapshot) { return; }
        const $body = $root.find('.network-rows').empty();
        const allRules = snapshot.rules || [];
        const directions = {in: {{ lang._('Incoming') | json_encode }}, out: {{ lang._('Outgoing') | json_encode }}, any: {{ lang._('Any direction') | json_encode }}};
        const interfaces = (snapshot.interfaces || []).slice();
        if (allRules.some(rule => !interfaces.some(iface => iface.device === rule.device))) {
            interfaces.push({interface: '', device: '', description: {{ lang._('Other rule scopes') | json_encode }}});
        }
        interfaces.forEach(function (iface) {
            const rules = allRules.filter(rule => iface.device ? rule.device === iface.device
                : !(snapshot.interfaces || []).some(item => item.device === rule.device));
            const $row = $('<tr>').append($('<td>').append($('<strong>').text(text(iface.description)))
                .append($('<small class="text-muted">').css('display', 'block').text(text(iface.interface))));
            ['tcp', 'udp'].forEach(function (protocol) {
                const $cell = $('<td>');
                if (!snapshot.rules_available) {
                    $cell.text({{ lang._('Unavailable') | json_encode }});
                } else {
                    const values = [];
                    rules.filter(rule => rule.protocols.includes(protocol) || rule.protocols.includes('any')).forEach(function (rule) {
                        const value = rule.family + ' · ' + directions[rule.direction] + ' · ' + (rule.ports === '*' ? {{ lang._('All destination ports') | json_encode }} : text(rule.ports));
                        if (!values.includes(value)) { values.push(value); }
                    });
                    if (!values.length) { $cell.addClass('text-muted').text({{ lang._('No interface-specific TUN rule') | json_encode }}); }
                    values.forEach(value => $cell.append($('<div>').text(value)));
                }
                $row.append($cell);
            });
            const item = dns.find(item => item.interface === iface.interface);
            const paths = {mihomo: 'Mihomo', unbound: 'Unbound', manual: {{ lang._('Manual') | json_encode }},
                pending: {{ lang._('Not confirmed') | json_encode }}, none: {{ lang._('Not confirmed') | json_encode }}};
            $row.append($('<td>').text(item ? (paths[item.path] || {{ lang._('Unavailable') | json_encode }}) : '—'));
            $body.append($row);
        });
        if (!interfaces.length) { $body.append($('<tr>').append($('<td colspan="4">').text({{ lang._('No interface data available.') | json_encode }}))); }
        const $details = $root.find('.network-details-body').empty();
        allRules.forEach(function (rule) {
            const $row = $('<tr>');
            const match = MihomoUI.ruleMatchText(rule);
            [rule.device || '—', rule.family + ' / ' + directions[rule.direction] + ' / ' + rule.protocols.join(', '), rule.source,
                rule.destination, rule.next_hop].forEach(function (value, index) {
                const $cell = $('<td>').text(text(value));
                if (index === 3 && match && snapshot.rules_available) {
                    const label = {{ lang._('Copy match') | json_encode }};
                    $cell.append($(copyTemplate.content.firstElementChild.cloneNode(true))
                        .attr('aria-label', label + ': ' + match)
                        .click(async function () {
                            const $button = $(this).prop('disabled', true);
                            const $state = $root.find('.network-copy-state').text('');
                            try {
                                await navigator.clipboard.writeText(match);
                                $state.text({{ lang._('Rule match copied.') | json_encode }});
                            } catch (error) {
                                const message = {{ lang._('Clipboard unavailable. Copy the rule match manually.') | json_encode }};
                                $state.text(message);
                                window.prompt(message, match);
                            } finally { $button.prop('disabled', false); }
                        }));
                }
                $row.append($cell);
            });
            $details.append($row);
        });
        if (!allRules.length) { $details.append($('<tr>').append($('<td colspan="5">').text(snapshot.rules_available
            ? {{ lang._('No TUN forwarding rules were observed in the loaded PF ruleset.') | json_encode }}
            : {{ lang._('The loaded PF ruleset could not be read.') | json_encode }}))); }
    }
    function refresh(done) {
        $root.find('.network-refresh').prop('disabled', true);
        ajaxGet('/api/mihomo/dashboard/runtime_status', {}, function (data, status) {
            done(status === 'success' && data && data.status === 'ok');
            $root.find('.network-refresh').prop('disabled', false);
            if (status !== 'success' || !data || data.status !== 'ok') {
                $root.find('.network-read-state').text({{ lang._('Read failed. The last result is retained.') | json_encode }});
                $(document).trigger('mihomo:runtime-unavailable');
                return;
            }
            snapshot = data;
            render();
            $root.find('.network-read-state').text({{ lang._('Updated') | json_encode }} + ' · ' + new Date(data.observed_at * 1000).toLocaleTimeString());
            $(document).trigger('mihomo:runtime', [data]);
        });
        if (!dnsPending && Date.now() - lastDns >= 60000) {
            dnsPending = true;
            ajaxGet('/api/mihomo/settings/dns_status', {}, function (data, status) {
                dnsPending = false;
                if (status === 'success' && data && data.status === 'ok') { lastDns = Date.now(); dns = data.interfaces || []; render(); }
            });
        }
    }
    const poller = new MihomoUI.Poller(refresh, 30000);
    $root.find('.network-refresh').click(function () { lastDns = 0; poller.refresh(); });
    $root.find('.network-details-toggle').click(function () {
        const $details = $root.find('.network-details');
        $details.toggleClass('hidden');
        $(this).attr('aria-expanded', !$details.hasClass('hidden'));
    });
    poller.refresh();
    document.addEventListener('visibilitychange', () => poller.visibilityChanged());
    window.addEventListener('pagehide', () => poller.stop());
});
</script>
<div class="content-box" id="{{ network_id }}" style="padding:14px; margin-bottom:15px;">
    <div style="display:flex; align-items:center; flex-wrap:wrap; gap:10px; margin-bottom:12px;">
        <h4 style="margin:0;">{{ lang._('Current forwarding') }}</h4>
        <small class="network-read-state text-muted" role="status">{{ lang._('Loading …') }}</small>
        <span style="margin-left:auto; display:flex; flex-wrap:wrap; gap:8px; align-items:center;">
            <a href="/ui/mihomo/settings#compare">{{ lang._('Configuration comparison') }}</a>
            <button type="button" class="network-details-toggle btn btn-default btn-sm" aria-controls="{{ network_id }}-details" aria-expanded="false">{{ lang._('Rule details') }}</button>
            <button type="button" class="network-refresh btn btn-default btn-sm" title="{{ lang._('Refresh') }}" aria-label="{{ lang._('Refresh') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'refresh']) }}</button>
        </span>
    </div>
    <div class="table-responsive"><table class="table table-condensed table-hover">
        <thead><tr><th>{{ lang._('Interface') }}</th><th>TCP → TUN</th><th>UDP → TUN</th><th>{{ lang._('Configured DNS path') }}</th></tr></thead>
        <tbody class="network-rows"><tr><td colspan="4">{{ lang._('Loading …') }}</td></tr></tbody>
    </table></div>
    <div id="{{ network_id }}-details" class="network-details hidden table-responsive">
        <p class="text-muted">{{ lang._('Loaded PF rules are shown here. Rule order, exceptions and core policies still affect traffic. DNS paths describe the configuration, not a client query test.') }}</p>
        <p class="text-muted">{{ lang._('Rules without an interface limit may match multiple interfaces.') }}</p>
        <p class="network-copy-state text-muted" role="status" aria-live="polite"></p>
        <template class="network-copy-template">
            <button type="button" class="btn btn-default btn-xs network-copy-match" style="margin-left:8px;" title="{{ lang._('Copy match') }}">{{ partial('OPNsense/Mihomo/action_icon', ['icon':'copy']) }}</button>
        </template>
        <table class="table table-condensed table-hover"><thead><tr>
            <th>{{ lang._('Device') }}</th><th>{{ lang._('Protocol') }}</th><th>{{ lang._('Source') }}</th>
            <th>{{ lang._('Destination and conditions') }}</th><th>{{ lang._('Next hop') }}</th>
        </tr></thead><tbody class="network-details-body"></tbody></table>
    </div>
</div>
