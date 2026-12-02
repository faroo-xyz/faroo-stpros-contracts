"""Regression fixtures for fixed-block Legacy and V5 withdrawal reconciliation."""
import copy
import unittest
from unittest.mock import Mock, patch

from tools.lib import abi
from .assets import provisional_coverage
from tools.lib.keccak import keccak256
from .external import FIRST_V5_BLOCK, V4_IMPLEMENTATION, observe
from .inventory import STAKING
from .rpc import BudgetExceeded, RpcError
from .storage import EvidenceError


USER = '0x' + 'ab' * 20
POOL_A = '0x' + '01' * 32
POOL_B = '0x' + '02' * 32
SNAP = {'number': 22_236_845, 'hash': '0x' + '45' * 32}
PAGE = 'getUserActiveWithdrawalPoolsV5(address,uint256,uint256)'
IDS = 'getActiveWithdrawalRequestIdsV5(bytes32,address)'
REQUEST = 'getWithdrawalRequestV5(bytes32,address,uint256)'
LEGACY = 'getUserPendingUndelegations(address)'


def words(*values):
    return '0x' + ''.join(abi.enc_word(v) for v in values)


class MemoryStore(dict):
    def put(self, key, value):
        self[key] = copy.deepcopy(value)


class Fixture:
    def __init__(self):
        self.store = MemoryStore()
        self.inv = {'targets': {USER: {'name': 'SlpPharosProxy', 'abi': [],
                                      'abiStatus': 'AUTHENTICATED_RECORDED_RUNTIME'}}}
        self.calls = []
        self.checks = []
        legacy_row = [USER, POOL_A, 12, 100, 8, 0, 10, 2]
        processed_row = [USER, POOL_A, 22, 100, 8, 1, 21, 1]
        self.answers = {
            (LEGACY, (USER,)): words(32, 2, *legacy_row, *processed_row),
            (PAGE, (USER, 0, 64)): words(96, 1, 2, 1, POOL_B),
            (PAGE, (USER, 1, 64)): words(96, 2, 2, 1, POOL_A),
            (IDS, (POOL_A, USER)): words(32, 3, 41, 0, 41),
            (IDS, (POOL_B, USER)): words(32, 1, 0),
            (REQUEST, (POOL_A, USER, 0)): words(12, 10, 2, 100, 1),
            (REQUEST, (POOL_A, USER, 41)): words(23, 20, 3, 101, 1),
            (REQUEST, (POOL_B, USER, 0)): words(36, 30, 6, 101, 1),
        }

    def check_snapshot(self, snap):
        self.checks.append(copy.deepcopy(snap))

    def call(self, address, sig, args, block):
        self.calls.append((sig, tuple(args), block))
        key = (sig, tuple(args))
        if key in self.answers:
            value = self.answers[key]
            if isinstance(value, Exception):
                raise value
            return value
        if sig in ('getAllValidators()', 'registeredPools()'):
            return words(32, 0)
        if sig == 'getBlockchainInfo()':
            return words(100, SNAP['number'], 0)
        if sig in (PAGE, IDS, REQUEST, LEGACY):
            raise AssertionError(key)
        return words(0)


class WithdrawalsTest(unittest.TestCase):
    def setUp(self):
        self.fixture = Fixture()

    def observe(self):
        return observe(self.fixture, SNAP, [])

    def coverage(self, ext):
        return provisional_coverage({'slp': {'native': 5, 'WPROS': 0}}, ext, {'T': 10})

    def test_mixed_queues_without_active_stake(self):
        ext = self.observe()
        report = self.coverage(ext)
        # Includes two distinct Legacy/V5 requests with identical pool and economics.
        self.assertEqual(report['unbondingOrClaimableIncludingRewards'], 83)
        self.assertEqual(report['unbondingPrincipal'], 70)
        self.assertEqual(report['unbondingRewards'], 13)
        self.assertEqual(report['provisionalGrossAssets'], 88)
        self.assertEqual(report['principalMemoOnlyNotAddedAgain'], 70)
        self.assertEqual(ext['positions'][USER]['principalUnbondingOrClaimable'], 70)
        self.assertEqual([(r['poolId'], r['requestId']) for r in ext['positions'][USER]['pendingWithdrawalsV5']],
                         [(POOL_A, 0), (POOL_A, 41), (POOL_B, 0)])
        self.assertEqual(sum(sig == REQUEST for sig, _, _ in self.fixture.calls), 3)
        self.assertEqual({b for _, _, b in self.fixture.calls}, {SNAP['number']})
        self.assertTrue(all(s == SNAP for s in self.fixture.checks))
        self.assertEqual(len(self.fixture.checks), len(ext['withdrawalReads']) + 2)

    def test_incomplete_response_never_publishes_zero_or_partial_total(self):
        for key, bad in [
            ((PAGE, (USER, 0, 64)), words(96, 0, 2, 0)),
            ((PAGE, (USER, 1, 64)), words(96, 2, 3, 1, POOL_A)),
            ((PAGE, (USER, 1, 64)), words(96, 2, 2, 1, POOL_B)),
            ((IDS, (POOL_A, USER)), words(32, 2, 0)),
            ((IDS, (POOL_A, USER)), words(32, 0)),
            ((REQUEST, (POOL_A, USER, 0)), words(0, 0, 0, 0, 0)),
            ((REQUEST, (POOL_A, USER, 0)), words(12, 10, 2, 100, 2)),
            ((LEGACY, (USER,)), words(32, 1)),
            ((LEGACY, (USER,)), words(32, 1, USER, POOL_A, 12, 100, 8, 0, 10, 3)),
            ((REQUEST, (POOL_A, USER, 0)), words(15, 10, 2, 100, 1)),
            ((REQUEST, (POOL_A, USER, 0)), RpcError('transport')),
            ((LEGACY, (USER,)), RpcError('transport')),
        ]:
            with self.subTest(key=key, bad=bad):
                self.fixture = Fixture()
                self.fixture.answers[key] = bad
                ext = self.observe()
                self.assertTrue(ext['errors'])
                self.assertIsNone(ext['positions'][USER]['principalUnbondingOrClaimable'])
                self.assertIsNone(self.coverage(ext)['provisionalGrossAssets'])

    def test_historical_v4_requires_chain_height_and_both_runtime_identities(self):
        self.fixture.answers[('getImplAddress()', ())] = words(V4_IMPLEMENTATION)
        early = dict(SNAP, number=FIRST_V5_BLOCK - 1)
        mock_code = {STAKING: b'proxy', V4_IMPLEMENTATION: b'v4'}
        def rpc(method, args):
            if method == 'eth_chainId':
                return '0x688'
            self.assertEqual((method, args[1]), ('eth_getCode', hex(early['number'])))
            return '0x' + mock_code[args[0]].hex()
        self.fixture.rpc = Mock()
        self.fixture.rpc.call.side_effect = rpc
        with patch.dict('tools.reconcile.external.V4_RUNTIMES', {a: keccak256(c) for a, c in mock_code.items()}):
            ext = observe(self.fixture, early, [])
            self.assertEqual(ext['withdrawalQueues'], 'LEGACY_ONLY_AUTHENTICATED_V4')
            self.assertEqual(self.coverage(ext)['unbondingOrClaimableIncludingRewards'], 12)
            self.assertFalse(any(sig == PAGE for sig, _, _ in self.fixture.calls))
            for address in mock_code:
                with self.subTest(address=address), patch.dict(mock_code, {address: b'wrong'}):
                    with self.assertRaisesRegex(EvidenceError, 'V4 runtime'):
                        observe(self.fixture, early, [])
            self.fixture.rpc.call.side_effect = lambda *_: '0x1'
            with self.assertRaisesRegex(EvidenceError, 'wrong chain'):
                observe(self.fixture, early, [])
        self.assertEqual(self.coverage(self.observe())['unbondingOrClaimableIncludingRewards'], 83)

    def test_empty_v5_index_preserves_legacy(self):
        self.fixture.answers[(PAGE, (USER, 0, 64))] = words(96, 0, 0, 0)
        self.assertEqual(self.coverage(self.observe())['unbondingOrClaimableIncludingRewards'], 12)
        self.assertFalse(any(sig == IDS for sig, _, _ in self.fixture.calls))

    def test_later_snapshot_uses_current_amount_including_request_epoch_reward(self):
        self.fixture.answers[(LEGACY, (USER,))] = words(32, 0)
        self.assertEqual(self.coverage(self.observe())['unbondingOrClaimableIncludingRewards'], 71)
        self.fixture.answers[(REQUEST, (POOL_A, USER, 41))] = words(30, 20, 10, 101, 1)
        later = dict(SNAP, number=SNAP['number'] + 1, hash='0x' + '46' * 32)
        result = self.coverage(observe(self.fixture, later, []))
        self.assertEqual(result['unbondingOrClaimableIncludingRewards'], 78)
        self.assertEqual((result['unbondingPrincipal'], result['unbondingRewards']), (60, 18))
        self.assertEqual(result['provisionalGrossAssets'], 83)

    def test_historical_cache_requires_v5_observation(self):
        ext = {'positions': {USER: {'pools': [], 'pendingUndelegations': []}}}
        self.assertIsNone(self.coverage(ext)['unbondingOrClaimableIncludingRewards'])

    def test_withdrawal_query_retries_without_losing_legacy_evidence(self):
        key = (REQUEST, (POOL_A, USER, 41))
        result = self.fixture.answers[key]
        for bad in (RpcError('transport'), words(25, 20, 3, 101, 1)):
            with self.subTest(bad=bad):
                self.fixture = Fixture()
                self.fixture.answers[key] = bad
                ext = self.observe()
                self.assertEqual(len(ext['positions'][USER]['pendingUndelegations']), 2)
                self.assertIsNone(self.coverage(ext)['provisionalGrossAssets'])
                self.fixture.answers[key] = result
                self.assertEqual(self.coverage(self.observe())['provisionalGrossAssets'], 88)

    def test_interrupted_census_resumes_from_verified_raw_reads(self):
        key = (REQUEST, (POOL_A, USER, 41))
        good = self.fixture.answers[key]
        self.fixture.answers[key] = BudgetExceeded('per-run ceiling')
        with self.assertRaises(BudgetExceeded):
            self.observe()
        cached = self.fixture.store['cache/snapshots/external-state.json']
        self.assertFalse(cached['withdrawalCoverageComplete'])
        self.assertIsNone(self.coverage(cached)['provisionalGrossAssets'])
        self.fixture.calls.clear()
        self.fixture.answers[key] = good
        self.assertEqual(self.coverage(self.observe())['unbondingOrClaimableIncludingRewards'], 83)
        self.assertFalse(any(sig == PAGE or sig == LEGACY for sig, _, _ in self.fixture.calls))

    def test_reorg_does_not_publish_completed_observations(self):
        def check(snap):
            self.fixture.checks.append(snap)
            if len(self.fixture.checks) == 2:
                raise EvidenceError('snapshot hash mismatch')
        self.fixture.check_snapshot = check
        with self.assertRaisesRegex(EvidenceError, 'snapshot hash'):
            self.observe()
        cached = self.fixture.store.get('cache/snapshots/external-state.json', {})
        self.assertIsNone(self.coverage(cached)['provisionalGrossAssets'])
