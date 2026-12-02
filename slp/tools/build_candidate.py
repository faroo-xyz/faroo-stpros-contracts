#!/usr/bin/env python3
"""Build the versioned SLP v2 review candidate in an approved offline export."""
import argparse
import subprocess
import sys

sys.dont_write_bytecode = True
import build as deployed

VERSION = 'v2'
OUTPUT_ROOT = f'out-native/candidates/{VERSION}'


def check_layout(name, before, after):
    for old, new in zip(before, after, strict=True):
        if old['contract'] == name:
            old_layout = old['layout']
            new_layout = new['layout']
            deployed.require(
                new_layout['members'][:len(old_layout['members'])] == old_layout['members'],
                'historical business storage moved: ' + name,
            )
            old = {key: value for key, value in old.items() if key != 'layout'}
            new = {key: value for key, value in new.items() if key != 'layout'}
        deployed.require(old == new, 'namespace identity or inherited layout changed: ' + name)


def build_candidate(solc):
    deployed.approved_export()
    result_path = deployed.safe_path(f'{OUTPUT_ROOT}/manifest.json')
    result_path.unlink(missing_ok=True)
    reference = deployed.read_json('build-reference.json')
    manifest = deployed.read_json('candidate-build.json')
    historical_sha = deployed.sha(deployed.read('build-reference.json'))
    deployed.require(manifest['schema'] == 'faroo-slp-v2-candidate-v1'
                     and manifest['historicalReferenceSha256'] == historical_sha
                     and set(manifest) == {'schema', 'historicalReferenceSha256', 'sources', 'nativeStakingInterfaceSha256'}
                     and set(manifest['sources']) == set(deployed.NAMES), 'invalid candidate manifest')

    targets = reference['contracts']
    source_hashes = {targets[name]['source']: manifest['sources'][name] for name in deployed.NAMES}
    source_hashes[deployed.NATIVE_STAKING_INTERFACE] = manifest['nativeStakingInterfaceSha256']
    deps, _ = deployed.configuration(reference, source_hashes=source_hashes)
    solc = deployed.compiler_identity(solc, reference)

    result = {'schema': 'faroo-slp-candidate-result-v1', 'version': VERSION,
              'historicalReferenceSha256': historical_sha, 'compilerSha256': reference['compilerSha256'],
              'contracts': {}}
    for name in deployed.NAMES:
        target = targets[name]
        path = target['source']
        source_names = set(target['sourceNames'])
        source_names.add('@openzeppelin/contracts/utils/StorageSlot.sol')
        if name == 'SlpPharosProxy':
            source_names.update(targets['SlpPharosRewardsVault']['sourceNames'])
        std = deployed.source_input(target, deps, source_names)
        output = deployed.compile_input(std, solc)
        compiled = output['contracts'][path][name]
        selectors = compiled['evm']['methodIdentifiers']
        deployed.require(target['selectors'].items() <= selectors.items(), 'historical selector drift: ' + name)
        old_abi = deployed.read_json(target['implementationRecords'][0])['abi']
        deployed.require(all(entry in compiled['abi'] for entry in old_abi), 'historical ABI drift: ' + name)
        deployed.require(compiled['storageLayout'] == target['storageLayout'], 'linear storage drift: ' + name)
        layouts, _, _ = deployed.namespace_layouts(std, output, name, path, solc)
        check_layout(name, target['namespaces'], layouts)
        result['contracts'][name] = {
            'source': path,
            'inputSha256': deployed.sha(deployed.canonical(std)),
            'outputSha256': deployed.sha(deployed.canonical(output)),
            'runtimeKeccak': deployed.keccak256(bytes.fromhex(compiled['evm']['deployedBytecode']['object'])),
            'runtimeBytes': len(compiled['evm']['deployedBytecode']['object']) // 2,
            'addedAbi': [entry for entry in compiled['abi'] if entry not in old_abi],
            'addedSelectors': {key: value for key, value in selectors.items() if key not in target['selectors']},
            'namespaces': layouts,
        }
        for filename, value in (('input.json', std), ('output.json', output)):
            file = deployed.safe_path(f'{OUTPUT_ROOT}/{name}/{filename}')
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(deployed.canonical(value))
        print(f"{name}: {result['contracts'][name]['runtimeBytes']} runtime bytes; historical ABI and storage preserved")
    result_path.write_bytes(deployed.canonical(result))
    print('PASS: offline SLP v2 review candidate build')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--solc', required=True, help='Absolute path to the pinned installed compiler')
    args = parser.parse_args()
    try:
        build_candidate(args.solc)
    except (ValueError, OSError, KeyError, StopIteration, subprocess.SubprocessError) as exc:
        parser.exit(1, 'SLP candidate build refused: ' + str(exc) + '\n')
