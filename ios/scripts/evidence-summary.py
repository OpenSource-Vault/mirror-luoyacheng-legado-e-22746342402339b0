#!/usr/bin/env python3
"""Merge private E5 v2 reports; coverage is not independent parity certification."""
import argparse
import collections
import json
import pathlib
import re
import sys

ANDROID = 'aa8819f383933923c4355801420e531aa80482f5'
STAGES = ('import', 'authorization', 'search', 'detail-toc-load', 'detail', 'toc', 'storage', 'content', 'cache')
CLASSES = {'reference-mismatch', 'disabled-or-type', 'unsupported-rule', 'authorization-policy', 'resource-limit', 'invalid-response', 'transport-storage-or-runtime'}


def require(condition):
    if not condition:
        raise ValueError('invalid, duplicate or incompatible evidence')


def hex_string(value, size):
    return isinstance(value, str) and re.fullmatch(r'[0-9a-f]{%d}' % size, value) is not None


def read(path):
    with path.open('rb') as stream:
        data = stream.read(8 * 1024 * 1024 + 1)
    require(len(data) <= 8 * 1024 * 1024)
    return json.loads(data)


def summarize(static, batches):
    require(static['schemaVersion'] == 2 and static['scope'] == 'offline-static-preflight-only' and static['networkExecuted'] is False)
    corpus = static['corpusSHA256']
    require(hex_string(corpus, 64) and static['total'] == 464)
    require([row['ordinal'] for row in static['rows']] == list(range(1, 465)))
    revision, rows = None, {}
    for batch in batches:
        require(batch['schemaVersion'] == 2 and batch['scope'] == 'E5-real-batch' and batch['androidCommit'] == ANDROID and batch['corpusSHA256'] == corpus and batch['referenceProvidedByOperator'] is True)
        require(hex_string(batch['iosRevision'], 40) and hex_string(batch['manifestSHA256'], 64))
        if revision is None:
            revision = batch['iosRevision']
        require(revision == batch['iosRevision'] and 1 <= len(batch['results']) <= 20)
        for row in batch['results']:
            n, stage, matched, kind, completed = (row[k] for k in ('ordinal', 'stage', 'matched', 'classification', 'completed'))
            require(type(n) is int and 1 <= n <= 464 and n not in rows and type(matched) is bool)
            require(isinstance(completed, list) and completed == list(STAGES[:len(completed)]))
            if matched:
                require(stage == 'complete' and kind == 'matched' and len(completed) in (8, 9))
            else:
                require(stage in STAGES and kind in CLASSES and len(completed) == STAGES.index(stage))
            rows[n] = {'ordinal': n, 'stage': stage, 'matched': matched, 'classification': kind}
    matched = sum(row['matched'] for row in rows.values())
    return {'schemaVersion': 1, 'scope': 'operator-reference-coverage-only', 'androidCommit': ANDROID, 'iosRevision': revision, 'corpusSHA256': corpus, 'total': 464, 'attempted': len(rows), 'matched': matched, 'failed': len(rows) - matched, 'notRun': 464 - len(rows), 'unverifiedOrdinals': [n for n in range(1, 465) if n not in rows], 'failureCounts': dict(collections.Counter(row['stage'] + ':' + row['classification'] for row in rows.values() if not row['matched'])), 'allRowsMatched': matched == 464, 'independentParityCertified': False, 'rows': [rows[n] for n in sorted(rows)]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('static', type=pathlib.Path)
    parser.add_argument('batches', nargs='*', type=pathlib.Path)
    args = parser.parse_args()
    try:
        result = summarize(read(args.static), [read(path) for path in args.batches])
        print(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True))
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print('Invalid or incompatible evidence; no summary generated.', file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
