<?php

/*
 * os-mihomo 二次开发 —— mihomo external controller REST 客户端
 *
 * 仅由服务端（php-fpm）通过 loopback 访问 127.0.0.1:<port>，
 * 浏览器永远不直接接触该端口。所有请求 2~5 秒超时，服务未运行时优雅降级。
 *
 * Copyright (C) 2026  os-mihomo contributors
 * All rights reserved.
 * 详见 Config.php 头部的 BSD 许可条款。
 */

namespace OPNsense\Mihomo;

class Controller
{
    /** 默认测速地址（mihomo 官方推荐） */
    public const DEFAULT_TEST_URL = 'https://www.gstatic.com/generate_204';

    private const CONNECT_TIMEOUT = 2;
    private const REQUEST_TIMEOUT = 5;

    /**
     * 发起一次 REST 调用。
     *
     * @return array{ok: bool, code: int, data: mixed, error: string, raw: string}
     */
    public static function request(
        string $method,
        string $path,
        ?array $body = null,
        float $timeout = self::REQUEST_TIMEOUT
    ): array {
        $base = Config::controllerBase();
        if ($base === null) {
            return [
                'ok' => false,
                'code' => 0,
                'data' => null,
                'error' => gettext('External controller is not configured in the mihomo configuration file.'),
                'raw' => '',
            ];
        }

        $headers = ['Content-Type: application/json'];
        $secret = Config::secret();
        if ($secret !== '') {
            $headers[] = 'Authorization: Bearer ' . $secret;
        }

        $ch = curl_init($base . $path);
        curl_setopt_array($ch, [
            CURLOPT_CUSTOMREQUEST => strtoupper($method),
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_CONNECTTIMEOUT => self::CONNECT_TIMEOUT,
            CURLOPT_TIMEOUT => (int)ceil($timeout),
            CURLOPT_HTTPHEADER => $headers,
            CURLOPT_FOLLOWLOCATION => false,
        ]);
        if ($body !== null) {
            curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($body));
        }

        $raw = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
        $error = curl_error($ch);
        curl_close($ch);

        if ($raw === false) {
            return [
                'ok' => false,
                'code' => 0,
                'data' => null,
                'error' => $error !== '' ? $error : gettext('Unable to reach the mihomo external controller.'),
                'raw' => '',
            ];
        }

        $decoded = null;
        if ($raw !== '') {
            $decoded = json_decode($raw, true);
        }

        $ok = $code >= 200 && $code < 300;
        return [
            'ok' => $ok,
            'code' => $code,
            'data' => $decoded,
            'error' => $ok ? '' : sprintf(gettext('Controller responded with HTTP code %s.'), $code),
            'raw' => (string)$raw,
        ];
    }

    public static function get(string $path, float $timeout = self::REQUEST_TIMEOUT): array
    {
        return self::request('GET', $path, null, $timeout);
    }

    public static function put(string $path, array $body = []): array
    {
        return self::request('PUT', $path, $body);
    }

    public static function patch(string $path, array $body = []): array
    {
        return self::request('PATCH', $path, $body);
    }

    public static function delete(string $path): array
    {
        return self::request('DELETE', $path);
    }

    /** 控制器是否可达（用于状态横幅） */
    public static function isAlive(): bool
    {
        $result = self::get('/version', 2);
        return $result['ok'];
    }

    /** mihomo 版本信息；请求失败或响应不是数组时返回 null。 */
    public static function version(): ?array
    {
        $result = self::get('/version', 2);
        return $result['ok'] && is_array($result['data']) ? $result['data'] : null;
    }

    /** 运行中的配置（mode / log-level / ports …）；请求失败或响应不是数组时返回 null。 */
    public static function runningConfig(): ?array
    {
        $result = self::get('/configs', 3);
        return $result['ok'] && is_array($result['data']) ? $result['data'] : null;
    }

    /** 运行态顶层规则数；不展开规则集合，读取失败时返回 null。 */
    public static function ruleCount(): ?int
    {
        $result = self::get('/rules', 3);
        if (!$result['ok']) {
            return null;
        }
        // Preserve JSON object/array types: {"rules":{}} is not an empty list.
        $data = json_decode($result['raw']);
        $rules = is_object($data) ? ($data->rules ?? null) : null;
        return is_array($rules) ? count($rules) : null;
    }

    /**
     * 代理列表，整理成「组 + 成员」结构，附带最近一次延迟。
     *
     * @return array{groups: array, ready: bool, error: string}
     */
    public static function proxyGroups(): array
    {
        $result = self::get('/proxies', 5);
        if (!$result['ok'] || !is_array($result['data']['proxies'] ?? null)) {
            return ['groups' => [], 'ready' => false, 'error' => $result['error']];
        }

        $proxies = $result['data']['proxies'];
        $groups = [];
        // A shared node's history only needs to be read once per response, even if untested.
        $delays = [];
        foreach ($proxies as $name => $node) {
            if (!is_array($node['all'] ?? null)) {
                continue;   /* 非分组节点 */
            }
            $members = [];
            foreach ($node['all'] as $member) {
                $memberNode = $proxies[$member] ?? [];
                $history = is_array($memberNode['history'] ?? null) ? $memberNode['history'] : [];
                if (!array_key_exists($member, $delays)) {
                    $delays[$member] = null;
                    foreach (array_reverse($history) as $hist) {
                        if (isset($hist['delay'])) {
                            $delays[$member] = (int)$hist['delay'];
                            break;
                        }
                    }
                }
                $delay = $delays[$member];
                $members[] = [
                    'name' => $member,
                    'type' => (string)($memberNode['type'] ?? ''),
                    'delay' => $delay,
                    // Controller measurements, oldest first; never synthesize samples from polls.
                    'delay_history' => array_map(static function ($sample) {
                        $value = is_array($sample) ? ($sample['delay'] ?? null) : null;
                        return (is_int($value) || is_float($value)) && is_finite((float)$value) ? $value : null;
                    }, array_slice($history, -10)),
                    'selected' => ($member === ($node['now'] ?? null)),
                    'alive' => $delay !== null && $delay > 0,
                ];
            }
            $groups[] = [
                'name' => (string)$name,
                'type' => (string)($node['type'] ?? ''),
                'now' => (string)($node['now'] ?? ''),
                'canReset' => in_array($node['type'] ?? '', ['URLTest', 'Fallback'], true)
                    && is_string($node['fixed'] ?? null) && $node['fixed'] !== '',
                'members' => $members,
            ];
        }
        usort($groups, fn ($a, $b) => strcmp($a['name'], $b['name']));
        return ['groups' => $groups, 'ready' => true, 'error' => ''];
    }

    /** 选择分组内的节点 */
    public static function selectProxy(string $group, string $member): array
    {
        return self::put('/proxies/' . rawurlencode($group), ['name' => $member]);
    }

    /** Clear a manual override and let the core resume its configured group policy. */
    public static function resetProxy(string $group): array
    {
        $path = '/proxies/' . rawurlencode($group);
        $result = self::get($path);
        if (!$result['ok']) {
            return $result;
        }
        // DELETE is not a reset-to-default operation for Selector groups.
        if (!is_array($result['data'])
            || !in_array($result['data']['type'] ?? '', ['URLTest', 'Fallback'], true)) {
            return ['ok' => false, 'error' => gettext('Only URLTest and Fallback groups can resume automatic selection.')];
        }
        return self::delete($path);
    }

    /** 单节点延迟测速（毫秒；0/负数表示失败） */
    public static function testDelay(string $name, string $url = self::DEFAULT_TEST_URL, int $timeoutMs = 5000): array
    {
        $query = http_build_query(['timeout' => $timeoutMs, 'url' => $url]);
        $result = self::get('/proxies/' . rawurlencode($name) . '/delay?' . $query, 10);
        if (!$result['ok'] || !isset($result['data']['delay'])) {
            return ['ok' => false, 'delay' => -1, 'error' => $result['error'] ?: (string)($result['data']['message'] ?? '')];
        }
        return ['ok' => true, 'delay' => (int)$result['data']['delay'], 'error' => ''];
    }

    /** 运行态摘要：流量累计 / 连接数 / 内存 */
    public static function snapshot(): array
    {
        $result = self::get('/connections', 5);
        if (!$result['ok'] || !is_array($result['data'])) {
            return ['ready' => false, 'error' => $result['error'], 'connections' => []];
        }
        $data = $result['data'];
        return [
            'ready' => true,
            'error' => '',
            'downloadTotal' => (int)($data['downloadTotal'] ?? 0),
            'uploadTotal' => (int)($data['uploadTotal'] ?? 0),
            'memory' => (int)($data['memory'] ?? 0),
            'connections' => is_array($data['connections'] ?? null) ? $data['connections'] : [],
        ];
    }

    /** Top clients by transferred bytes on active connections, before any grid paging/filtering. */
    public static function connectionClients(array $connections): array
    {
        $clients = [];
        foreach ($connections as $connection) {
            if (!is_array($connection)) {
                continue;
            }
            $metadata = is_array($connection['metadata'] ?? null) ? $connection['metadata'] : [];
            $source = $metadata['sourceIP'] ?? '';
            // Canonicalize IPv6 spellings; missing/invalid addresses share an unknown bucket.
            $source = is_string($source) && filter_var($source, FILTER_VALIDATE_IP)
                ? inet_ntop(inet_pton($source)) : '';
            if (!isset($clients[$source])) {
                $clients[$source] = ['source' => $source, 'connections' => 0, 'download' => 0, 'upload' => 0];
            }
            $clients[$source]['connections']++;
            foreach (['download', 'upload'] as $direction) {
                $bytes = $connection[$direction] ?? 0;
                $clients[$source][$direction] += is_numeric($bytes) ? max(0, (int)$bytes) : 0;
            }
        }
        $clients = array_values($clients);
        usort($clients, static function ($a, $b) {
            return (($b['download'] + $b['upload']) <=> ($a['download'] + $a['upload']))
                ?: strcmp($a['source'], $b['source']);
        });
        return ['rows' => array_slice($clients, 0, 10), 'total' => count($clients)];
    }

    /**
     * 连接列表 → 前端表格行（含流量格式化所需的原始字节数）。
     * 处理 mihomo 的 metadata 字段差异（host / destinationIP / sniffHost）。
     */
    public static function connectionRows(): array
    {
        $snapshot = self::snapshot();
        if (!$snapshot['ready']) {
            return $snapshot + ['rows' => []];
        }
        $rows = [];
        foreach ($snapshot['connections'] as $conn) {
            $meta = $conn['metadata'] ?? [];
            $host = (string)($meta['host'] ?? '');
            if ($host === '') {
                $host = (string)($meta['destinationIP'] ?? ($meta['sniffHost'] ?? ''));
            }
            $chains = $conn['chains'] ?? [];
            $rows[] = [
                'id' => (string)($conn['id'] ?? ''),
                'host' => $host,
                // Only expose validated, bare copy values. Keep display/search fields unchanged.
                'sourceIP' => self::bareConnectionIp($meta['sourceIP'] ?? null),
                'destinationIP' => self::bareConnectionIp($meta['destinationIP'] ?? null),
                'sniffHost' => (string)($meta['sniffHost'] ?? ''),
                'process' => (string)($meta['process'] ?? ''),
                'processPath' => (string)($meta['processPath'] ?? ''),
                'source' => (string)($meta['sourceIP'] ?? '') . (isset($meta['sourcePort']) ? ':' . $meta['sourcePort'] : ''),
                'destination' => (string)($meta['destinationIP'] ?? '') . (isset($meta['destinationPort']) ? ':' . $meta['destinationPort'] : ''),
                'network' => strtoupper((string)($meta['network'] ?? '')),
                'type' => strtoupper((string)($meta['type'] ?? '')),
                'rule' => (string)($conn['rule'] ?? ''),
                'rulePayload' => (string)($conn['rulePayload'] ?? ''),
                'chain' => implode(' → ', array_reverse($chains)),
                'outbound' => (string)(end($chains) ?: ''),
                'download' => (int)($conn['download'] ?? 0),
                'upload' => (int)($conn['upload'] ?? 0),
                'start' => (string)($conn['start'] ?? ''),
            ];
        }
        return $snapshot + ['rows' => $rows];
    }

    /**
     * Aggregate the same live snapshot used by the grid, before search and paging.
     * Selection is exact. Never expand a stale or malformed selection to all rows.
     */
    public static function connectionBreakdown(array $rows, mixed $field, mixed $selected): ?array
    {
        if (!in_array($field, ['outbound', 'rule', 'sourceIP', 'process', 'network'], true)
            || !is_string($selected) || ($selected !== '' && !preg_match('/^[0-9a-f]{64}$/D', $selected))) {
            return null;
        }
        $groups = [];
        $matches = [];
        $download = $upload = 0;
        foreach ($rows as $row) {
            $name = (string)($row[$field] ?? '');
            if ($field === 'sourceIP') {
                $name = filter_var($name, FILTER_VALIDATE_IP) ? inet_ntop(inet_pton($name)) : '';
            }
            // An opaque, field-specific identifier survives WebGUI HTML encoding
            // and also lets the unreported-name group be selected explicitly.
            if (!isset($groups[$name])) {
                $groups[$name] = [
                    'key' => hash('sha256', $field . "\0" . $name),
                    'name' => $name, 'count' => 0, 'download' => 0, 'upload' => 0,
                ];
            }
            $down = max(0, (int)($row['download'] ?? 0));
            $up = max(0, (int)($row['upload'] ?? 0));
            $download += $down;
            $upload += $up;
            $groups[$name]['count']++;
            $groups[$name]['download'] += $down;
            $groups[$name]['upload'] += $up;
            if ($groups[$name]['key'] === $selected) {
                $matches[] = $row;
            }
        }
        $groups = array_values($groups);
        usort($groups, static function ($a, $b) {
            return (($b['download'] + $b['upload']) <=> ($a['download'] + $a['upload']))
                ?: ($b['count'] <=> $a['count']) ?: strcmp($a['name'], $b['name']);
        });
        $top = array_slice($groups, 0, 8);
        if ($matches && !in_array($selected, array_column($top, 'key'), true)) {
            // Keep a selected group visible if the live ranking changes.
            foreach ($groups as $group) {
                if ($group['key'] === $selected) {
                    $top[] = $group;
                    break;
                }
            }
        }
        return [
            'rows' => $selected === '' ? $rows : $matches,
            'summary' => [
                'field' => $field, 'selected' => $selected, 'total' => count($groups),
                'count' => count($rows), 'download' => $download, 'upload' => $upload, 'rows' => $top,
            ],
        ];
    }

    private static function bareConnectionIp(mixed $value): string
    {
        return is_string($value) && filter_var($value, FILTER_VALIDATE_IP) !== false ? $value : '';
    }

    /** Read-only top-level rules in controller order; never return the raw response. */
    public static function ruleRows(): array
    {
        $result = self::get('/rules');
        $rules = $result['data']['rules'] ?? null;
        $unavailable = ['ready' => false, 'rows' => []];
        if (!$result['ok'] || !is_array($rules) || !array_is_list($rules)) {
            return $unavailable;
        }
        $rows = [];
        foreach ($rules as $index => $rule) {
            // Reject incomplete snapshots rather than silently changing rule order.
            if (!is_array($rule) || !is_string($rule['type'] ?? null)
                || !is_string($rule['payload'] ?? null) || !is_string($rule['proxy'] ?? null)) {
                return $unavailable;
            }
            $rows[] = [
                'position' => $index + 1,
                'type' => $rule['type'],
                'payload' => $rule['payload'],
                'proxy' => $rule['proxy'],
            ];
        }
        return ['ready' => true, 'rows' => $rows];
    }

    /** 关闭单条连接（id 为空时关闭全部） */
    public static function closeConnection(string $id = ''): array
    {
        return self::delete('/connections' . ($id !== '' ? '/' . rawurlencode($id) : ''));
    }

    /** 切换运行模式 */
    public static function setMode(string $mode): array
    {
        if (!in_array($mode, ['rule', 'global', 'direct'], true)) {
            return ['ok' => false, 'error' => gettext('Invalid mode.'), 'code' => 0, 'data' => null, 'raw' => ''];
        }
        return self::patch('/configs', ['mode' => $mode]);
    }

    /** 运行期修改日志等级（等价于编辑 config.yaml 后的 PATCH） */
    public static function setLogLevel(string $level): array
    {
        if (!in_array($level, ['debug', 'info', 'warning', 'error', 'silent'], true)) {
            return ['ok' => false, 'error' => gettext('Invalid log level.'), 'code' => 0, 'data' => null, 'raw' => ''];
        }
        return self::patch('/configs', ['log-level' => $level]);
    }
}
