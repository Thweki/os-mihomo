<?php

/*
 * os-mihomo —— 路由策略（按接口/源分流）接口
 *
 * 提供 OPNsense 原生的表格 CRUD（search/get/set/add/del/toggle），
 * 以及三个自定义动作：
 *   options  下拉数据（接口 + 代理组）
 *   preview  预览将要写入 config.yaml 的规则（只读，不落盘）
 *   apply    渲染规则 -> configd(root) 落盘 config.yaml 与订阅模板（mihomo -t 校验 + 自动备份）
 *   status   只读状态：每个接口当前是否真的会经过 mihomo
 *
 * Copyright (C) 2026  os-mihomo contributors
 * All rights reserved. 详见 models/OPNsense/Mihomo/Config.php 头部的 BSD 许可条款。
 */

namespace OPNsense\Mihomo\Api;

use OPNsense\Base\ApiMutableModelControllerBase;
use OPNsense\Core\Backend;
use OPNsense\Core\Config as CoreConfig;
use OPNsense\Mihomo\Config;
use OPNsense\Mihomo\RequestParamsTrait;
use OPNsense\Mihomo\WriteCoordinator;
use OPNsense\Mihomo\NetworkConfig;
use OPNsense\Mihomo\ActionResult;

class RoutingController extends ApiMutableModelControllerBase
{
    use RequestParamsTrait;

    protected static $internalModelName = 'mihomo';
    protected static $internalModelClass = '\OPNsense\Mihomo\Mihomo';

    /* ------------------------------------------------------------------ *
     * 表格 CRUD（与核心防火墙规则页同一套方法名）
     * ------------------------------------------------------------------ */

    public function searchRuleAction()
    {
        return $this->searchBase('policyRouting.rule', null, 'interface');
    }

    public function getRuleAction($uuid = null)
    {
        $lock = new WriteCoordinator();
        $result = $this->asDialogChoices($this->getBase('mihomo', 'policyRouting.rule', $uuid));
        $result['version'] = WriteCoordinator::revision('/conf/config.xml');
        return $result;
    }

    public function setRuleAction($uuid)
    {
        $this->throwReadOnly();
        $lock = new WriteCoordinator();
        if (!hash_equals(WriteCoordinator::revision('/conf/config.xml'), $this->stringParam('version'))) {
            return ['result' => 'failed'] + ActionResult::make('failed', false, 'conflict', 'Policy changed; reload before saving.');
        }
        return $this->setBase('mihomo', 'policyRouting.rule', $uuid);
    }

    public function addRuleAction()
    {
        $this->throwReadOnly();
        $lock = new WriteCoordinator();
        if (!hash_equals(WriteCoordinator::revision('/conf/config.xml'), $this->stringParam('version'))) {
            return ['result' => 'failed'] + ActionResult::make('failed', false, 'conflict', 'Policy changed; reload before saving.');
        }
        return $this->addBase('mihomo', 'policyRouting.rule');
    }

    public function delRuleAction($uuid)
    {
        $this->throwReadOnly();
        $lock = new WriteCoordinator();
        return $this->delBase('policyRouting.rule', $uuid);
    }

    public function toggleRuleAction($uuid, $enabled = null)
    {
        $this->throwReadOnly();
        $lock = new WriteCoordinator();
        return $this->toggleBase('policyRouting.rule', $uuid, $enabled);
    }

    /* ------------------------------------------------------------------ *
     * 下拉数据与预览
     * ------------------------------------------------------------------ */

    /**
     * 接口（带描述与网段）与代理组，供对话框下拉使用。
     */
    public function optionsAction()
    {
        return [
            'status' => 'ok',
            'interfaces' => $this->interfaceChoices(),
            'targets' => $this->targetChoices(),
            'tun_enabled' => Config::bool('tun.enable'),
            'auto_route' => Config::bool('tun.auto-route'),
        ];
    }

    /** 可绑定接口：值 + 友好标签（描述 + 网段） */
    private function interfaceChoices(): array
    {
        $subnets = $this->bindableInterfaces();
        $descr = [];
        try {
            $cfg = CoreConfig::getInstance()->object();
            foreach ($cfg->interfaces->children() as $name => $node) {
                $descr[$name] = trim((string)$node->descr);
            }
        } catch (\Throwable $e) {
            /* 取不到描述就用接口名 */
        }

        $interfaces = [];
        foreach ($subnets as $name => $cidr) {
            $label = !empty($descr[$name]) ? sprintf('%s (%s)', $descr[$name], $name) : $name;
            $interfaces[$name] = [
                'value' => $name,
                'label' => sprintf('%s — %s', $label, $cidr),
                'subnet' => $cidr,
            ];
        }
        ksort($interfaces);

        return array_values($interfaces);
    }

    /** 可选的代理出口：config.yaml 里的代理组 */
    private function targetChoices(): array
    {
        $targets = [];
        foreach (Config::policyTargets() as $group) {
            $targets[] = ['value' => $group, 'label' => $group];
        }
        return $targets;
    }

    /**
     * 对话框里的下拉要的是「选项字典」形状。
     *
     * 框架的 setFormData()（/usr/local/opnsense/www/js/opnsense.js）在 <select> 绑到
     * **纯字符串**时会抛 `TypeError: Cannot use 'in' operator to search for 'length' in opt2`，
     * 异常会中断整个对话框的填充 —— 模态框压根不显示，也就是「行编辑打不开」（实测）。
     * 所以这里只在**返回给对话框的数据**上把 interface / target 转成
     * {值: {value: 标签, selected: 0|1}}；模型里它们仍是 TextField，校验与存储不变。
     */
    private function asDialogChoices(array $result): array
    {
        if (!isset($result['mihomo']) || !is_array($result['mihomo'])) {
            return $result;
        }
        $lists = [
            'interface' => $this->interfaceChoices(),
            'target' => $this->targetChoices(),
        ];
        foreach ($lists as $field => $choices) {
            $current = (string)($result['mihomo'][$field] ?? '');
            $dict = [];
            $found = false;
            foreach ($choices as $item) {
                $value = (string)$item['value'];
                $selected = ($current !== '' && $value === $current) ? 1 : 0;
                $found = $found || $selected === 1;
                $dict[$value] = ['value' => (string)$item['label'], 'selected' => $selected];
            }
            /* 当前值已经不在列表里（接口改名/分组删掉）也要能显示出来，否则编辑会把值丢掉 */
            if ($current !== '' && !$found) {
                $dict[$current] = ['value' => $current, 'selected' => 1];
            }
            $result['mihomo'][$field] = $dict;
        }
        return $result;
    }

    /**
     * 预览：模型里的策略行会渲染成哪些 mihomo 规则。
     */
    public function previewAction()
    {
        $lock = new WriteCoordinator();
        $rules = $this->collectRows();
        $subnets = Config::interfaceSubnets();
        $lines = Config::renderPolicyRules($rules, $subnets);

        $known = Config::policyTargets();
        $warnings = [];
        if ($lines === []) {
            $warnings[] = gettext('No rule would be generated: every row is disabled, has no source, or has no outbound selected.');
        }
        foreach ($rules as $row) {
            if ($row['scope'] === 'direct' || $row['target'] === '') {
                continue;
            }
            if (!in_array($row['target'], $known, true)) {
                $warnings[] = sprintf(
                    gettext('Proxy group "%s" does not exist in the current configuration file.'),
                    $row['target']
                );
            }
            if ($row['source'] === '' && !isset($subnets[$row['interface']])) {
                $warnings[] = sprintf(
                    gettext('Interface "%s" has no IPv4 network; set a source explicitly.'),
                    $row['interface']
                );
            }
        }
        if (!Config::bool('tun.enable')) {
            $warnings[] = gettext('TUN is disabled: these rules are written and validated, but no traffic reaches mihomo yet.');
        }

        $sample = Config::applyPolicyBlock(
            "rules:\n  - GEOSITE,private,DIRECT\n  - MATCH,DIRECT\n",
            $lines
        );

        return [
            'status' => 'ok',
            'rules' => $lines,
            'warnings' => $warnings,
            'sample' => $sample,
            'version' => WriteCoordinator::version([Config::FILE, '/usr/local/etc/mihomo/sub/template_config.yaml', '/conf/config.xml']),
            'targets' => $known,
        ];
    }

    /**
     * 应用：把渲染结果交给 configd（root）写入 config.yaml 与订阅模板。
     */
    public function applyAction()
    {
        $result = ['status' => 'failed', 'messages' => []];
        if (!$this->request->isPost()) {
            $result['message'] = gettext('POST required.');
            return $result;
        }
        $this->throwReadOnly();

        if (!Config::exists()) {
            $result['message'] = sprintf(
                gettext('Configuration file %s is missing. Install the plugin first.'),
                Config::FILE
            );
            return $result;
        }

        $expected = WriteCoordinator::revisions([Config::FILE, '/usr/local/etc/mihomo/sub/template_config.yaml', '/conf/config.xml']);
        ksort($expected);
        if (!hash_equals(hash('sha256', json_encode($expected, JSON_UNESCAPED_SLASHES)), $this->stringParam('version'))) {
            return ActionResult::make('failed', false, 'conflict', 'Policy or configuration changed; preview again.');
        }
        $lines = Config::renderPolicyRules($this->collectRows(), Config::interfaceSubnets());

        try {
            $staging = Config::createStagingFile(json_encode(
                ['rules' => $lines, 'expected' => $expected],
                JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES
            ));
        } catch (\Throwable $e) {
            $result['message'] = $e->getMessage();
            return $result;
        }

        $backend = new Backend();
        $output = trim((string)$backend->configdpRun('mihomo policy-apply', [$staging]));
        $decoded = json_decode($output, true);
        if (is_array($decoded)) {
            return $decoded;
        }

        $result['message'] = $output === '' ? gettext('(no output)') : $output;
        return $result;
    }

    /**
     * 只读状态：每个接口当前是否真的会经过 mihomo。
     */
    public function statusAction()
    {
        $subnets = Config::interfaceSubnets();
        $tunEnabled = Config::bool('tun.enable');
        $autoRoute = Config::bool('tun.auto-route');

        /* OPNsense 侧是否已经存在策略路由（P12-2 才会创建，这里只做只读判断） */
        $gatewayExists = false;
        $ruleExists = false;
        try {
            $cfg = CoreConfig::getInstance()->object();
            /* 网关：模型挂载点是 //OPNsense/Gateways */
            if (isset($cfg->OPNsense->Gateways)) {
                foreach ($cfg->OPNsense->Gateways->gateway_item as $item) {
                    if ((string)$item->name === 'MIHOMO_TUN') {
                        $gatewayExists = true;
                    }
                }
            }
            if (isset($cfg->filter->rule)) {
                foreach ($cfg->filter->rule as $rule) {
                    if (
                        (string)$rule->gateway === 'MIHOMO_TUN'
                        && stripos((string)$rule->descr, 'Mihomo policy routing') !== false
                    ) {
                        $ruleExists = true;
                    }
                }
            }
        } catch (\Throwable $e) {
            /* 只读判断失败不阻塞页面 */
        }

        $rows = [];
        foreach ($this->collectRows(true) as $row) {
            if ($row['source'] === '') {
                $row['source'] = (string)($subnets[$row['interface']] ?? '');
            }
            if (!$tunEnabled) {
                $row['state'] = 'inactive';
                $row['note'] = gettext('TUN is disabled: traffic does not reach mihomo.');
            } elseif ($row['firewall'] === 'auto' && !($gatewayExists && $ruleExists)) {
                $row['state'] = 'pending';
                $row['note'] = gettext('Waiting for the OPNsense side: interface, gateway and policy routing rule.');
            } elseif ($row['firewall'] === 'manual') {
                $row['state'] = 'manual';
                $row['note'] = gettext('Manual: make sure the interface is policy routed into the TUN device.');
            } else {
                $row['state'] = 'active';
                $row['note'] = gettext('Policy routing is in place.');
            }
            $rows[] = $row;
        }

        return [
            'status' => 'ok',
            'tun_enabled' => $tunEnabled,
            'auto_route' => $autoRoute,
            'gateway' => $gatewayExists,
            'firewall_rule' => $ruleExists,
            'rows' => $rows,
        ];
    }

    /* ------------------------------------------------------------------ *
     * 网络侧（OPNsense）：接口 / 网关 / 策略路由规则
     *
     * 只对「已启用 + 策略路由=自动」的行生效；未列出的接口一条规则都不加。
     * 实际写入由 configd(root) 的 policy_net.php 完成：只增不改 + config.xml 备份 + 可回滚。
     * ------------------------------------------------------------------ */

    /** 网络侧现状（只读） */
    public function netstatusAction()
    {
        return $this->configdJson('policy-net-check');
    }

    /** 可用于绑定的接口（排除回环/动态接口） */
    private function bindableInterfaces(): array
    {
        $subnets = Config::interfaceSubnets();
        unset($subnets['lo0']);
        return $subnets;
    }

    /** 网络侧变更计划（只读，供弹窗展示） */
    public function netplanAction()
    {
        $staging = null;
        try {
            $staging = $this->writeStaging($this->netPayload());
            return $this->configdJson('policy-net-plan', [$staging]);
        } catch (\Throwable $e) {
            return ['status' => 'failed', 'message' => $e->getMessage()];
        } finally {
            if ($staging !== null) {
                @unlink($staging);
            }
        }
    }

    /** 应用网络侧变更（写 config.xml + filter reload）。interfaces 为空 = 全部解绑 */
    public function netapplyAction()
    {
        $result = ['status' => 'failed', 'messages' => []];
        if (!$this->request->isPost()) {
            $result['message'] = gettext('POST required.');
            return $result;
        }
        $this->throwReadOnly();

        try {
            $payload = $this->netPayload($this->stringParam('version'));
        } catch (\Throwable $e) {
            return ['status' => 'failed', 'message' => $e->getMessage()];
        }
        $interfaces = $payload['interfaces'];

        /* 顺序很重要（首绑实测报过「网关无效」）：
         *   ① 先建接口 + 网关（此时还不写规则，所以不带自检）
         *   ② 再写浮动规则 —— 网关已在 config.xml 里，模型校验才通得过
         *   ③ 最后 reload + 自检 pf 里是否真有 route-to；没有就把刚写的规则撤掉
         */
        $messages = [];

        /* ① 接口 + 网关 */
        try {
            $r1 = $this->callNetScript($payload + ['verify' => false]);
        } catch (\Throwable $e) {
            $result['message'] = $e->getMessage();
            return $result;
        }
        if (($r1['status'] ?? '') !== 'ok') {
            return $r1;
        }
        $messages = array_merge($messages, $r1['messages'] ?? []);

        /* ② 浮动规则 */
        try {
            $rules = $this->syncFloatingRules($interfaces, (string)($r1['version'] ?? ''), $r1['backup'] ?? null);
            $messages = array_merge($messages, $rules['messages']);
            $payload['version'] = $rules['version'];
        } catch (\Throwable $e) {
            return [
                'status' => 'failed',
                'messages' => $messages,
                'message' => sprintf(gettext('Firewall rules could not be updated: %s'), $e->getMessage()),
            ];
        }

        /* ③ 生效 + 自检 */
        try {
            $r3 = $this->callNetScript($payload + ['verify_only' => true]);
        } catch (\Throwable $e) {
            $r3 = ['status' => 'failed', 'message' => $e->getMessage()];
        }
        $messages = array_merge($messages, $r3['messages'] ?? []);

        if (($r3['status'] ?? '') === 'ok') {
            return [
                'status' => 'ok',
                'messages' => $messages,
                'diff' => $r1['diff'] ?? '',
                'state' => $r3['state'] ?? ($r1['state'] ?? []),
            ];
        }

        /* 自检没过：把刚写的规则撤掉，宁可"没绑定"也不要留下"看着绑了其实没生效" */
        try {
            $recovery = $this->syncFloatingRules([], $payload['version']);
            $messages = array_merge($messages, $recovery['messages']);
            $cleanup = $this->callNetScript([
                'interfaces' => [], 'verify_only' => true, 'version' => $recovery['version'],
            ]);
            $messages = array_merge($messages, $cleanup['messages'] ?? []);
        } catch (\Throwable $e) {
            $cleanup = ['status' => 'failed', 'message' => $e->getMessage()];
        }
        return [
            'status' => 'failed',
            'messages' => $messages,
            'rollback' => $cleanup,
            'message' => trim((string)($r3['message'] ?? '')) . "\n"
                . (($cleanup['status'] ?? '') === 'ok'
                    ? gettext('Firewall rules were removed and loaded PF bindings were verified as empty.')
                    : gettext('Firewall cleanup was not confirmed: ') . ($cleanup['message'] ?? gettext('(no output)'))),
        ];
    }

    /**
     * 在核心防火墙模块里维护本插件的浮动规则：
     *   · 每个绑定接口：先「内网直达」（无网关）× N，再「策略路由」（带网关）——顺序即优先级
     *   · 未绑定的接口：删除其规则
     * 规则用 description 标记（Mihomo local bypass (x) / Mihomo policy routing (x)）。
     */
    private function syncFloatingRules(array $interfaces, string $version, ?string $backup = null): array
    {
        $transaction = new NetworkConfig($version);
        try {
            $messages = [];
            $model = new \OPNsense\Firewall\Filter();
            $subnets = $this->bindableInterfaces();

            /* 现有本插件规则：description → uuid 列表（同一描述出现多次视为重复，保留一个）
             * 注意：描述里必须带**来源接口**，否则两个绑定接口会生成同名规则，
             * 去重逻辑会把其中一条（本该保留的）删掉 —— 实测踩过。 */
            $existing = [];
            foreach ($model->rules->rule->iterateItems() as $uuid => $node) {
                if (preg_match('/^Mihomo (bypass|policy) \(([^)]*)\)$/', (string)$node->description, $m)) {
                    $existing[$m[1] . '(' . $m[2] . ')'][] = $uuid;
                }
            }
            $existingKey = [];
            foreach ($existing as $key => $uuids) {
                $existingKey[$key] = $uuids[0];
            }

            /* 期望集合：绑定接口的内网直达 + 策略路由（键与 description 一致，便于比对）
             * 键里必须同时含来源与目标，否则两个接口会撞名（见上方注释）。 */
            $desired = [];
            foreach ($interfaces as $iface) {
                foreach (array_keys($subnets) as $destIface) {
                    if ($destIface === $iface) {
                        continue;
                    }
                    $label = $iface . ' -> ' . $destIface;
                    $desired['bypass(' . $label . ')'] = ['kind' => 'bypass', 'iface' => $iface, 'dest' => $destIface, 'label' => $label];
                }
                $desired['policy(' . $iface . ')'] = ['kind' => 'policy', 'iface' => $iface, 'dest' => '', 'label' => $iface];
            }

            /* 删除不再需要的规则 + 同名重复项 */
            $removed = 0;
            foreach ($existing as $key => $uuids) {
                if (!isset($desired[$key])) {
                    foreach ($uuids as $uuid) {
                        $model->rules->rule->del($uuid);
                        $removed++;
                    }
                } else {
                    foreach (array_slice($uuids, 1) as $uuid) {
                        $model->rules->rule->del($uuid);
                        $removed++;
                    }
                }
            }
            if ($removed > 0) {
                $messages[] = sprintf('firewall: %d obsolete/duplicate rules removed', $removed);
            }

            /* 添加缺失的（浮动规则：不设置 interface；sequence 留空由框架按浮动组递增分配，
               保证「内网直达」排在「策略路由」之前） */
            $added = 0;
            foreach ($desired as $key => $spec) {
                if (isset($existingKey[$key])) {
                    continue;
                }
                $rule = $model->rules->rule->Add();
                $rule->enabled = '1';
                $rule->action = 'pass';
                $rule->quick = '1';
                $rule->ipprotocol = 'inet';
                $rule->direction = 'in';
                $rule->description = sprintf('Mihomo %s (%s)', $spec['kind'], $spec['label']);
                if ($spec['kind'] === 'policy') {
                    $rule->source_net = $spec['iface'];
                    $rule->destination_net = 'any';
                    $rule->gateway = 'MIHOMO_TUN';
                } else {
                    $rule->source_net = $spec['iface'];
                    $rule->destination_net = $spec['dest'];
                }
                $added++;
            }
            if ($added > 0) {
                $messages[] = sprintf('firewall: %d floating rules added (%s)', $added, implode(', ', $interfaces));
            }
            if ($added === 0 && $removed === 0 && count($existingKey) === count($desired)) {
                $messages[] = 'firewall: floating rules already in place';
            }

            $validations = $model->performValidation();
            foreach ($validations as $validation) {
                if ($validation->getType() === 'error') {
                    throw new \RuntimeException((string)$validation);
                }
            }
            $model->serializeToConfig();
            $version = $transaction->save();
            $transaction->advanceBackup($backup, $version);

            return ['messages' => $messages, 'version' => $version];
        } finally {
            $transaction->close();
        }
    }

    /** 回滚最近一次网络侧改动 */
    public function netrollbackAction()
    {
        if (!$this->request->isPost()) {
            return ['status' => 'failed', 'message' => gettext('POST required.')];
        }
        $this->throwReadOnly();
        return $this->configdJson('policy-net-rollback');
    }

    /** 需要自动策略路由的接口列表 */
    private function netPayload(?string $version = null): array
    {
        $transaction = new NetworkConfig($version);
        try {
            $interfaces = [];
            foreach ($this->collectRows(true) as $row) {
                if ($row['enabled'] === '0' || $row['firewall'] !== 'auto') {
                    continue;
                }
                $interfaces[$row['interface']] = true;
            }
            /* 网关地址留空 -> 由 policy_net.php 从 ifconfig 推断 */
            return ['interfaces' => array_keys($interfaces), 'gateway' => '', 'version' => $transaction->version];
        } finally {
            $transaction->close();
        }
    }

    private function writeStaging(array $payload): string
    {
        return Config::createStagingFile(json_encode(
            $payload,
            JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES
        ));
    }

    /** 调一次 policy-net-apply（自动清理暂存文件） */
    private function callNetScript(array $payload): array
    {
        $staging = $this->writeStaging($payload);
        try {
            return $this->configdJson('policy-net-apply', [$staging]);
        } finally {
            @unlink($staging);
        }
    }

    private function configdJson(string $action, array $args = []): array
    {
        $backend = new Backend();
        $output = trim((string)$backend->configdpRun('mihomo ' . $action, $args));
        $decoded = json_decode($output, true);
        if (is_array($decoded)) {
            return $decoded;
        }
        return [
            'status' => 'failed',
            'message' => $output === '' ? gettext('(no output)') : $output,
        ];
    }

    /* ------------------------------------------------------------------ *
     * 绑定自检 / 配置历史
     * ------------------------------------------------------------------ */

    /** 绑定自检：把测试流量真的送进 TUN，回报出口 IP 与命中的规则 */
    public function selftestAction()
    {
        if (!$this->request->isPost()) {
            return ['status' => 'failed', 'message' => gettext('POST required.')];
        }
        $this->throwReadOnly();
        $subnets = Config::interfaceSubnets();
        $tests = [];
        foreach ($this->collectRows(true) as $row) {
            if ($row['enabled'] === '0' || $row['firewall'] !== 'auto') {
                continue;
            }
            $srcIp = Config::interfaceIp($row['interface']);
            if ($srcIp === '') {
                continue;
            }
            $tests[] = [
                'interface' => $row['interface'],
                'source' => $row['source'] !== '' ? $row['source'] : ($subnets[$row['interface']] ?? ''),
                'src_ip' => $srcIp,
                'target' => $row['target'],
            ];
        }
        if ($tests === []) {
            return [
                'status' => 'failed',
                'message' => gettext('Nothing to test: no enabled row requests a firewall rule.'),
            ];
        }

        $staging = null;
        try {
            $staging = $this->writeStaging(['tests' => $tests]);
            return $this->configdJson('selftest', [$staging]);
        } catch (\Throwable $e) {
            return ['status' => 'failed', 'message' => $e->getMessage()];
        } finally {
            if ($staging !== null) {
                @unlink($staging);
            }
        }
    }

    /** 配置历史：列出时间戳备份 */
    public function historyAction()
    {
        $files = glob(Config::FILE . '.bak.*') ?: [];
        rsort($files);
        $rows = [];
        $current = is_file(Config::FILE) ? filesize(Config::FILE) : 0;
        foreach (array_slice($files, 0, 20) as $file) {
            $rows[] = [
                'ts' => str_replace(Config::FILE . '.bak.', '', $file),
                'size' => filesize($file),
                'current_size' => $current,
            ];
        }
        return ['status' => 'ok', 'rows' => $rows, 'current_ts' => date('Ymd_His'), 'version' => WriteCoordinator::revision(Config::FILE)];
    }

    /** 配置历史：某个备份的内容与差异 */
    public function historyShowAction($ts = '')
    {
        $lock = new WriteCoordinator();
        $file = $this->backupPath($ts);
        if ($file === null) {
            return ['status' => 'failed', 'message' => gettext('Backup not found.')];
        }
        $old = (string)file_get_contents($file);
        $new = is_file(Config::FILE) ? (string)file_get_contents(Config::FILE) : '';
        return [
            'status' => 'ok',
            'ts' => $ts,
            'content' => $old,
            'version' => WriteCoordinator::revision(Config::FILE),
            'diff' => $this->lineDiff($old, $new),
        ];
    }

    /** 配置历史：从备份还原（校验后落盘，当前文件自动备份） */
    public function historyRestoreAction()
    {
        $result = ['status' => 'failed', 'messages' => []];
        if (!$this->request->isPost()) {
            $result['message'] = gettext('POST required.');
            return $result;
        }
        $this->throwReadOnly();
        $ts = (string)$this->request->getPost('ts', 'string', '');
        $file = $this->backupPath($ts);
        if ($file === null) {
            $result['message'] = gettext('Backup not found.');
            return $result;
        }
        $backend = new Backend();
        $version = $this->stringParam('version');
        if ($version === '') {
            return ActionResult::make('failed', false, 'conflict', 'Reload configuration history before restoring.');
        }
        return ActionResult::parse((string)$backend->configdpRun('mihomo config-restore', [$file, $version]));
    }

    private function backupPath(string $ts): ?string
    {
        if (!preg_match('/^[A-Za-z0-9_]{8,64}$/', $ts)) {
            return null;
        }
        $file = Config::FILE . '.bak.' . $ts;
        return is_file($file) && !is_link($file) ? $file : null;
    }

    /** 极简逐行差异（给界面看，不追求 patch 精度） */
    private function lineDiff(string $old, string $new): string
    {
        $a = preg_split("/\r\n|\n|\r/", $old) ?: [];
        $b = preg_split("/\r\n|\n|\r/", $new) ?: [];
        $lines = [];
        $shown = 0;
        $max = max(count($a), count($b));
        for ($i = 0; $i < $max && $shown < 60; $i++) {
            $left = $a[$i] ?? null;
            $right = $b[$i] ?? null;
            if ($left === $right) {
                continue;
            }
            if ($left !== null && !in_array($left, $b, true)) {
                $lines[] = sprintf('%-4d - %s', $i + 1, $left);
            }
            if ($right !== null && !in_array($right, $a, true)) {
                $lines[] = sprintf('%-4d + %s', $i + 1, $right);
            }
            $shown++;
        }
        return implode("\n", $lines);
    }

    /* ------------------------------------------------------------------ *
     * 内部：从模型收集策略行
     * ------------------------------------------------------------------ */

    /**
     * @param bool $withFlags 是否附带 uuid/firewall 等状态字段
     */
    private function collectRows(bool $withFlags = false): array
    {
        $rows = [];
        foreach ($this->getModel()->policyRouting->rule->iterateItems() as $uuid => $item) {
            $row = [
                'enabled' => (string)$item->enabled,
                'interface' => (string)$item->interface,
                'source' => (string)$item->source,
                'scope' => (string)$item->scope,
                'target' => (string)$item->target,
            ];
            if ($withFlags) {
                $row['uuid'] = (string)$uuid;
                $row['firewall'] = (string)$item->firewall;
                $row['descr'] = (string)$item->descr;
            }
            $rows[] = $row;
        }
        return $rows;
    }
}
