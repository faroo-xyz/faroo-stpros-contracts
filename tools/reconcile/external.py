"""Provisional external observations; successful ABI calls are NOT code/source attestation.

Legacy schema source: PharosNetwork/contracts 003d086e4746eec1d7f5ea9b9663b0c151cefc37,
IStaking.sol Git blob e01382dc7459b79cb22c983ce7fb2c8892351391.
V5 withdrawals use the native active-pool, request-ID and request-detail views.
"""
from tools.lib import abi
from tools.lib.keccak import keccak256
from .inventory import STAKING, ZERO, event, number
from .rpc import RpcError
from .storage import EvidenceError

STAKING_ABI = [event(n, [('delegator', 'address', True), ('poolId', 'bytes32', True),
                          ('amount', 'uint256', False)] + extra) for n, extra in [
    ('StakeDelegated', [('effectiveEpoch', 'uint256', False)]),
    ('StakeUndelegated', [('unlockEpoch', 'uint256', False)]),
    ('StakeCancelled', [('epochNumber', 'uint256', True)]),
    ('RewardClaimed', []), ('RewardsCompounded', [])]]
STAKING_ABI.append(event('DelegatorWithdrawClaimed', [('delegator', 'address', True), ('poolId', 'bytes32', True), ('amount', 'uint256', False), ('epochNumber', 'uint256', True)]))
STAKING_ABI.append(event('StakeClaimed', [('user', 'address', True), ('amount', 'uint256', False)]))
STAKING_ABI.append(event('CoinMinted', [('beneficiary', 'address', True), ('reason', 'uint8', True), ('amount', 'uint256', False)]))
SOURCE = 'https://github.com/PharosNetwork/contracts/blob/003d086e4746eec1d7f5ea9b9663b0c151cefc37/src/staking/interfaces/IStaking.sol'


def slps(inv):
    return [addr for addr, t in inv['targets'].items() if t['name'].startswith('SlpPharosProxy')]


# Pacific switched from this V4 implementation to V5 at block 21,482,740.
FIRST_V5_BLOCK = 21_482_740
V4_IMPLEMENTATION = '0x874e39d44a2b3da5697decd9d44a2416ad8004d5'
V4_RUNTIMES = {
    STAKING: '0xa556a9adc47326095f40ba388c70d3533ac9f422f83fcebebc067c72df73aecf',
    V4_IMPLEMENTATION: '0x92dbbfa47c0b9d34fc536bdc7413bf51bb685dafb443545d5ef2c87a199a6621',
}


def _authenticated_v4(collector, block, impl_word):
    if block >= FIRST_V5_BLOCK or impl_word != '0x' + abi.enc_word(V4_IMPLEMENTATION):
        return False
    if number(collector.rpc.call('eth_chainId', [])) != 1672:
        raise EvidenceError('wrong chain for historical Pacific V4 withdrawals')
    for address, expected in V4_RUNTIMES.items():
        code = collector.rpc.call('eth_getCode', [address, hex(block)])
        if keccak256(bytes.fromhex(code.removeprefix('0x'))) != expected:
            raise EvidenceError('historical Pacific V4 runtime mismatch')
    return True


def _legacy_withdrawals(read, user, epoch):
    fields = ['delegator', 'poolId', 'amount', 'unlockEpoch', 'pendingWithdrawWindow',
              'processed', 'principalAmount', 'rewardAmount']
    # Preserve the historical integer representation of addresses, pool IDs and flags.
    schema = {'type': 'tuple[]', 'components': [{'type': 'uint256'} for _ in fields]}
    tuples, = read('getUserPendingUndelegations(address)', [user], [schema])
    rows = []
    for values in tuples:
        row = dict(zip(fields, values))
        if row['delegator'] != int(user, 16) or row['processed'] not in (0, 1):
            raise ValueError('invalid Legacy withdrawal identity or processed flag')
        if not row['processed'] and row['amount'] != row['principalAmount'] + row['rewardAmount']:
            raise ValueError('Legacy withdrawal amount differs from principal plus reward')
        row['maturedAtSnapshotEpoch'] = epoch >= row['unlockEpoch'] if epoch is not None else None
        rows.append(row)
    return rows


def _withdrawals_v5(read, user, epoch):
    """The active withdrawal index includes pools whose active stake is already zero."""
    limit = 64
    cursor = 0
    expected_total = None
    pools = set()
    while True:
        page, next_cursor, total = read('getUserActiveWithdrawalPoolsV5(address,uint256,uint256)',
                                        [user, cursor, limit], ['bytes32[]', 'uint256', 'uint256'])
        if (expected_total is not None and total != expected_total or len(page) > limit or
                next_cursor != cursor + len(page) or next_cursor > total or not page and cursor != total):
            raise ValueError('inconsistent V5 pool pagination')
        expected_total = total
        pools.update(page)
        if len(pools) != next_cursor:
            raise ValueError('duplicate V5 pool in withdrawal index')
        if next_cursor == total:
            break
        cursor = next_cursor

    rows = []
    for pool in sorted(pools):
        ids, = read('getActiveWithdrawalRequestIdsV5(bytes32,address)', [pool, user], ['uint256[]'])
        if not ids:
            raise ValueError('active V5 withdrawal pool has no request IDs')
        for request_id in sorted(set(ids)):
            amount, principal, reward, unlock, exists = read(
                'getWithdrawalRequestV5(bytes32,address,uint256)', [pool, user, request_id],
                ['uint256', 'uint256', 'uint256', 'uint256', 'bool'])
            if not exists or amount != principal + reward:
                raise ValueError('active V5 request missing or amount differs from principal plus reward')
            rows.append({'poolId': pool, 'requestId': request_id, 'amount': amount, 'principalAmount': principal,
                         'rewardAmount': reward, 'unlockEpoch': unlock, 'exists': exists,
                         'maturedAtSnapshotEpoch': epoch >= unlock if epoch is not None else None})
    return rows


def observe(collector, snap, logs):
    store, inv = collector.store, collector.inv
    out = store.get('cache/snapshots/external-state.json', {})
    if out.get('snapshot') != snap:
        out = {'snapshot': snap, 'source': SOURCE, 'status': 'UNVERIFIED', 'reads': {}, 'positions': {}, 'roles': {}, 'errors': {}}
    block = snap['number']
    collector.check_snapshot(snap)
    out['withdrawalCoverageComplete'] = False
    out['positions'] = {}
    store.put('cache/snapshots/external-state.json', out)
    withdrawal_reads = out.setdefault('withdrawalReads', {})
    positions = {}

    def read_withdrawal(sig, args, types):
        key = STAKING + ':' + sig + ':' + ','.join(str(arg) for arg in args)
        raw = withdrawal_reads.get(key)
        if raw is None:
            raw = collector.call(STAKING, sig, args, block)
        schema = [{'type': t} if isinstance(t, str) else t for t in types]
        values = abi.decode_parameters(schema, raw)
        if abi.encode_parameters(schema, values).lower() != raw.lower():
            raise ValueError('noncanonical withdrawal ABI response')
        if key not in withdrawal_reads:
            # Checkpoint hash-checked reads so a tight RPC budget can resume mid-page.
            collector.check_snapshot(snap)
            withdrawal_reads[key] = raw
            if sig == 'getUserPendingUndelegations(address)':
                out['reads'][key] = raw  # Preserve the historical raw evidence key.
            out['errors'].pop(key, None)
            store.put('cache/snapshots/external-state.json', out)
        return values

    def withdrawal_error(key, user, error):
        out['errors'][key] = str(error)
        if isinstance(error, ValueError):
            # Retry inconsistent provider responses without discarding other SLPs' progress.
            for read_key in list(withdrawal_reads):
                if user in read_key.rsplit(':', 1)[1].split(','):
                    del withdrawal_reads[read_key]

    def call(addr, sig, args=(), fresh=False):
        key = addr + ':' + sig + ':' + ','.join(str(x) for x in args)
        if not fresh and key in out['reads']:
            return out['reads'][key]
        try:
            value = collector.call(addr, sig, args, block)
            out['errors'].pop(key, None)
            out['reads'][key] = value
            store.put('cache/snapshots/external-state.json', out)
            return value
        except RpcError:
            out['errors'][key] = 'UNAVAILABLE'
            store.put('cache/snapshots/external-state.json', out)
            return None

    def array(raw, kind='bytes32'):
        return abi.decode_parameters([{'type': kind + '[]'}], raw)[0] if raw else []

    # Pool list is discovery only; historical pools are added from SLP/Staking logs.
    all_pools = array(call(STAKING, 'getAllValidators()'))
    if len(all_pools) > 512:
        raise EvidenceError('staking pool discovery exceeds bounded 512 pools')
    current_epoch_raw = call(STAKING, 'getBlockchainInfo()')
    epoch = abi.dec_uint(current_epoch_raw) if current_epoch_raw else None
    out['stakingImplementation'] = call(STAKING, 'getImplAddress()', fresh=block < FIRST_V5_BLOCK)
    legacy_only = _authenticated_v4(collector, block, out['stakingImplementation'])
    out['withdrawalQueues'] = 'LEGACY_ONLY_AUTHENTICATED_V4' if legacy_only else 'LEGACY_AND_V5'
    for addr in slps(inv):
        legacy_key = addr + ':pending'
        v5_key = addr + ':withdrawalsV5'
        pending_rows = v5_rows = None
        try:
            pending_rows = _legacy_withdrawals(read_withdrawal, addr, epoch)
            out['errors'].pop(legacy_key, None)
        except (RpcError, ValueError) as exc:
            withdrawal_error(legacy_key, addr, exc)
        try:
            v5_rows = [] if legacy_only else _withdrawals_v5(read_withdrawal, addr, epoch)
            out['errors'].pop(v5_key, None)
        except (RpcError, ValueError) as exc:
            withdrawal_error(v5_key, addr, exc)
        principal = None
        if pending_rows is not None and v5_rows is not None:
            principal = (sum(r['principalAmount'] for r in pending_rows if not r['processed']) +
                         sum(r['principalAmount'] for r in v5_rows))
        positions[addr] = {'pools': [], 'pendingUndelegations': pending_rows, 'pendingWithdrawalsV5': v5_rows,
            'principalNotUnbonding': None,
            'principalUnbondingOrClaimable': principal,
            'classification': 'PROVISIONAL; principalStake and pendingWithdrawStake are memos. Outstanding Legacy and V5 request amounts include their reward components.'}
        if inv['targets'][addr]['abiStatus'] == 'UNVERIFIED_IMPLEMENTATION':
            out['errors'][addr + ':activePosition'] = 'UNVERIFIED_IMPLEMENTATION'
            continue
        out['errors'].pop(addr + ':activePosition', None)
        pools = set(all_pools) | set(array(call(addr, 'registeredPools()')))
        for log in logs:
            if log['address'].lower() == addr and len(log['topics']) > 2:
                pools.add(log['topics'][2])
        # Only recognized pool events should introduce pool IDs; role addresses are excluded below.
        historical = set()
        for log in logs:
            if log['address'].lower() == addr:
                for e in inv['targets'][addr]['abi']:
                    if e.get('type') == 'event' and any(p['name'] == 'poolId' for p in e['inputs']) and log['topics'] and abi.event_topic(abi.item_signature(e)) == log['topics'][0]:
                        historical.add(abi.decode_event(e, log['topics'], log['data'])['args']['poolId'])
        pools = set(all_pools) | set(array(call(addr, 'registeredPools()'))) | historical
        rows = []
        for pool in sorted(pools):
            raw = call(STAKING, 'getDelegator(bytes32,address)', [pool, addr])
            if not raw:
                continue
            words = abi.words(raw)
            if len(words) != 9:
                out['errors'][addr + ':' + pool] = 'ABI_SHAPE_MISMATCH'
                continue
            values = [int(x, 16) for x in words]
            if not any(values):
                continue
            keys = ['principalStake', 'activeStakeIncludingCompoundedRewards', 'accumulatedRewardPerShare',
                    'settledRewards', 'pendingStakeIncludingCompoundedRewards', 'pendingWithdrawStake',
                    'pendingWithdrawWindow', 'totalRewardsClaimed', 'isPendingUndelegate']
            row = dict(zip(keys, values), poolId=pool)
            reward = call(STAKING, 'getDelegatorReward(bytes32,address)', [pool, addr])
            row['unclaimedRewards'] = abi.dec_uint(reward) if reward else None
            rows.append(row)
        positions[addr].update(pools=rows, principalNotUnbonding=sum(r['principalStake'] for r in rows))
        call(addr, 'totalBonded()')
        call(addr, 'totalUnbonded()')
        call(addr, 'getBridgeVault()')
        call(addr, 'getRewardsVault()')
    # Enumerate both roles even if they are absent from current documentation.
    for addr, target in inv['targets'].items():
        if target['abiStatus'] not in ('UNVERIFIED_SOURCE_HINT', 'RECORDED_LOCAL_ORIGIN_MANIFEST', 'AUTHENTICATED_RECORDED_RUNTIME'):
            continue
        roles = {}
        for role in ('0x' + '00' * 32, keccak256(b'WHITELIST_ROLE')):
            raw = call(addr, 'getRoleMemberCount(bytes32)', [role])
            if not raw:
                continue
            count = abi.dec_uint(raw)
            if count > 128:
                out['errors'][addr + ':' + role] = 'ROLE_COUNT_BOUND_EXCEEDED'
                continue
            members = []
            for i in range(count):
                member = call(addr, 'getRoleMember(bytes32,uint256)', [role, i])
                if member:
                    members.append(abi.dec_addr(member))
            roles[role] = members
        out['roles'][addr] = roles
        if 'RewardsVault' in target['name']:
            call(addr, 'getSlpPharosProxy()')
            call(addr, 'getVTokenOracle()')
            call(addr, 'getWPROS()')
    collector.check_snapshot(snap)
    out['positions'] = positions
    out['withdrawalCoverageComplete'] = bool(positions) and len(positions) == len(slps(inv)) and all(
        p['pendingUndelegations'] is not None and p['pendingWithdrawalsV5'] is not None for p in positions.values())
    store.put('cache/snapshots/external-state.json', out)
    return out


def observe_proxy_slots(collector, snap):
    """Record external proxy implementation/admin slots without assuming proxy shape."""
    from .inventory import IMPL_SLOT
    out = collector.store.get('cache/snapshots/external-state.json', {})
    if out.get('snapshot') != snap:
        out = {'snapshot': snap, 'source': SOURCE, 'status': 'UNVERIFIED', 'reads': {}, 'positions': {}, 'roles': {}, 'errors': {}}
    slots = out.setdefault('proxySlots', {})
    admin_slot = hex(int(keccak256(b'eip1967.proxy.admin'), 16) - 1)
    for addr, target in collector.inv['targets'].items():
        if target['abiStatus'] not in ('UNVERIFIED_SOURCE_HINT', 'RECORDED_LOCAL_ORIGIN_MANIFEST', 'AUTHENTICATED_RECORDED_RUNTIME', 'UNVERIFIED_IMPLEMENTATION') or addr in slots:
            continue
        row = {'interpretation': 'Raw EIP-1967 observations; proxy/source identity remains unverified'}
        for label, slot in [('implementation', IMPL_SLOT), ('admin', admin_slot)]:
            try:
                raw = collector.rpc.call('eth_getStorageAt', [addr, slot, hex(snap['number'])])
                row[label] = abi.dec_addr(raw)
            except (RpcError, ValueError):
                row[label] = None
        code = collector.rpc.call('eth_getCode', [addr, hex(snap['number'])])
        row['runtimeKeccak'] = keccak256(bytes.fromhex(code[2:]))
        if row.get('admin') and row['admin'] != ZERO:
            try:
                row['adminOwner'] = abi.dec_addr(collector.call(row['admin'], 'owner()', [], snap['number']))
            except (RpcError, ValueError):
                row['adminOwner'] = None
        slots[addr] = row
        collector.store.put('cache/snapshots/external-state.json', out)
    return slots


def verify_fixed_contracts(collector, snap):
    """Check recorded non-proxy governance contracts and the legacy WPROS runtime."""
    import json
    from .inventory import ROOT
    from .storage import digest
    cases = [('ProxyAdmin', 'deployments/mainnet/DefaultProxyAdmin.json'),
             ('TimelockController', 'deployments/mainnet/v4/TimelockController.json'),
             ('WPROS', 'tests/fixtures/legacy/mainnet/WPROS.json')]
    out = collector.store.get('cache/snapshots/fixed-code-identities.json', {})
    if out.get('snapshot') != snap:
        out = {'snapshot': snap, 'entries': {}}
    for name, path in cases:
        if name in out['entries']:
            continue
        data = (ROOT / path).read_bytes()
        record = json.loads(data)
        address = record['address'].lower()
        expected = record.get('runtimeKeccak')
        if not expected:
            runtime = record['deployedBytecode']
            runtime = runtime.get('object') if isinstance(runtime, dict) else runtime
            expected = keccak256(bytes.fromhex(runtime.removeprefix('0x')))
        code = collector.rpc.call('eth_getCode', [address, hex(snap['number'])])
        actual = keccak256(bytes.fromhex(code.removeprefix('0x')))
        out['entries'][name] = {'address': address, 'expected': expected, 'actual': actual,
                               'status': 'PASS' if actual == expected else 'FAIL', 'record': path,
                               'recordSha256': digest(data)}
        if name == 'WPROS':
            prior = collector.boundary['context'].get('fixed-code-identities', {}).get('entries', {}).get(name, {}) if collector.boundary else {}
            if prior.get('status') == 'PASS' and prior.get('recordSha256') == digest(data):
                out['entries'][name]['atAuditStart'] = prior['atAuditStart']
            else:
                first = collector.rpc.call('eth_getCode', [address, hex(collector.inv['start'])])
                out['entries'][name]['atAuditStart'] = keccak256(bytes.fromhex(first.removeprefix('0x')))
            if out['entries'][name]['atAuditStart'] != expected:
                out['entries'][name]['status'] = 'FAIL'
        collector.store.put('cache/snapshots/fixed-code-identities.json', out)
    return out


def discover_proxy_admin_history(collector, plan):
    """Backfill the independently deployed admin discovered in external proxy slots."""
    import json
    from .inventory import ROOT
    from .storage import canonical, digest
    out = collector.store.get('cache/snapshots/external-state.json', {})
    template_path = 'deployments/mainnet/DefaultProxyAdmin.json'
    template = json.loads((ROOT / template_path).read_text())
    runtime = template['deployedBytecode']
    runtime = runtime.get('object') if isinstance(runtime, dict) else runtime
    expected = keccak256(bytes.fromhex(runtime.removeprefix('0x')))
    added = []
    for admin in sorted({r['admin'] for r in out.get('proxySlots', {}).values() if r.get('admin') and r['admin'] != ZERO}):
        code = collector.rpc.call('eth_getCode', [admin, hex(plan['snapshot']['number'])])
        actual = keccak256(bytes.fromhex(code.removeprefix('0x')))
        out.setdefault('adminCodeIdentity', {})[admin] = {'runtimeKeccak': actual,
            'matchesRecordedProxyAdminRuntime': actual == expected, 'reference': template_path,
            'snapshot': plan['snapshot']}
        if admin in collector.inv['targets']:
            continue
        collector.inv['targets'][admin] = dict(name='External ProxyAdmin', address=admin,
            start=collector.inv['start'], abi=template['abi'],
            abiStatus='RECORDED_RUNTIME_MATCH' if actual == expected else 'UNVERIFIED_SOURCE_HINT', known={})
        scope = {'filter': {'address': admin}, 'start': collector.inv['start'], 'label': 'External ProxyAdmin history ' + admin}
        scope['id'] = digest(canonical(scope['filter']))[:24]
        if scope['id'] not in {s['id'] for s in plan['scopes']}:
            plan['scopes'].append(scope)
            added.append(scope)
    collector.store.put('cache/snapshots/external-state.json', out)
    collector.store.put('cache/snapshots/inventory.json', collector.inv)
    collector.store.put('checkpoints/plan.json', plan)
    if added:
        collector.sync(dict(plan, scopes=added))
    return bool(added)


def authenticate_incremental(collector, snap, logs):
    """Carry immutable recorded source identities only after current runtime/slot checks.

    No source checkout, compiler or fixed-snapshot closeout is rerun. Changed versions
    require an explicitly reviewed historical ABI timeline before decoding their events.
    """
    from .inventory import PROXY_ABI, decode
    from .storage import canonical, digest
    proof = collector.store.get('cache/snapshots/p0-closeout-attestation.json')
    out = {'snapshot': snap, 'sourceProofSha256': digest(canonical(proof)), 'entries': {}, 'scope': 'Current runtime correspondence only; no reward/backing certification'}
    from .incremental import same
    external_state = collector.store.get('cache/snapshots/external-state.json', {})
    slots = external_state.get('proxySlots', {}) if same(external_state.get('snapshot'), snap) else {}
    for address, target in collector.inv['targets'].items():
        if not (target['name'].startswith('SlpPharosProxy') or 'RewardsVault' in target['name']):
            continue
        row = {'status': 'UNVERIFIED', 'reason': 'Authenticated source mapping missing', 'upgradeEvents': []}
        original = proof.get('proxies', {}).get(address) if proof and proof.get('status') == 'PASS' else None
        if original and original.get('status') == 'PASS' and proof['snapshot']['number'] <= snap['number']:
            impl = original['implementation']
            binding = proof['implementations'][impl]
            if digest(canonical(binding['abi'])) != binding['abiSha256'] or original['abi'] != binding['abi'] + PROXY_ABI:
                raise EvidenceError('authenticated ABI checksum mismatch')
            row.update(implementation=slots.get(address, {}).get('implementation'),
                       sourceSnapshot=proof['snapshot'], sourceIdentity={k: binding[k] for k in
                       ('runtimeKeccak', 'metadataSha256', 'abiSha256', 'sourceKeccak256', 'recordSha256', 'compilerInputSha256')})
            upgrades = []
            for log in logs:
                if log['address'].lower() == address and number(log['blockNumber']) > proof['snapshot']['number']:
                    event = decode(log, PROXY_ABI)
                    if event and event['name'] == 'BeaconUpgraded':
                        upgrades.append({'implementation': 'UNVERIFIED_BEACON', 'block': number(log['blockNumber']), 'transaction': log['transactionHash']})
                    if event and event['name'] == 'Upgraded':
                        upgrades.append({'implementation': event['args']['implementation'].lower(),
                                         'block': number(log['blockNumber']), 'transaction': log['transactionHash']})
            row['upgradeEvents'] = upgrades
            slot = slots.get(address, {})
            if not slot.get('implementation') or not slot.get('runtimeKeccak'):
                row.update(status='UNVERIFIED', reason='Current snapshot proxy slot/runtime evidence missing')
            elif (slot.get('implementation') != impl or slot.get('runtimeKeccak') != original['runtimeKeccak'] or
                    any(e['implementation'] != impl for e in upgrades)):
                row.update(status='BLOCKED', reason='Unknown or changed implementation/proxy history; ABI timeline requires verified mapping')
            elif binding.get('status') != 'PASS':
                row.update(status='BLOCKED', reason='Source identity is not authenticated')
            else:
                try:
                    code = collector.rpc.call('eth_getCode', [impl, hex(snap['number'])])
                    actual = keccak256(bytes.fromhex(code.removeprefix('0x')))
                    row['currentRuntimeKeccak'] = actual
                    row.update(status='PASS' if actual == binding['runtimeKeccak'] else 'BLOCKED',
                               reason='Current implementation matches authenticated full runtime' if actual == binding['runtimeKeccak'] else 'Current runtime differs from authenticated implementation')
                except RpcError:
                    row.update(status='UNVERIFIED', reason='Current implementation runtime unavailable')
            row['adminChanged'] = slot.get('admin') != original['admin']
        out['entries'][address] = row
    collector.store.put('cache/snapshots/incremental-external.json', out)
    return out


def bound_inventory(inv, proof, current, snap):
    """Never install an old external ABI unless this snapshot proves its runtime history."""
    import copy
    from .inventory import PROXY_ABI
    from .incremental import same
    from .storage import canonical, digest
    if same(current.get('snapshot'), snap) and current.get('sourceProofSha256') != digest(canonical(proof)):
        raise EvidenceError('snapshot source proof binding mismatch')
    result = copy.deepcopy(inv)
    for address, target in result['targets'].items():
        if not (target['name'].startswith('SlpPharosProxy') or 'RewardsVault' in target['name']):
            continue
        row = current.get('entries', {}).get(address, {}) if same(current.get('snapshot'), snap) else {}
        if row.get('status') == 'PASS' and proof and address in proof['proxies']:
            target['abi'] = proof['proxies'][address]['abi']
            target['abiStatus'] = 'AUTHENTICATED_RECORDED_RUNTIME'
        else:
            target['abi'] = PROXY_ABI
            target['abiStatus'] = 'UNVERIFIED_IMPLEMENTATION'
    return result
