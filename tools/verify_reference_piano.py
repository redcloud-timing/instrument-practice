"""Offline render of every key and tuning extremes; does not access a device."""
import json
import math
from pathlib import Path
import subprocess

from prepare_reference_piano import ROOT, RATE, measure


def main():
    bank = json.loads((ROOT / 'assets/audio/reference_piano/bank.json').read_text(encoding='utf-8'))
    directory = ROOT / 'build/piano_validation'
    directory.mkdir(parents=True, exist_ok=True)
    report = []
    for midi, a4 in [(m, 440) for m in range(21, 109)] + [(69, 438), (69, 442)]:
        sample = min(bank['samples'], key=lambda s: abs(s['midi'] - midi))
        target = a4 * 2 ** ((midi - 69) / 12)
        rate = target / sample['frequencyHz']
        output = directory / 'render.wav'
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(ROOT / sample['asset']),
                        '-af', f'asetrate={RATE * rate},aresample={RATE}', str(output)],
                       capture_output=True, check=True)
        actual = measure(output, target)
        error = 1200 * math.log2(actual / target)
        report.append({'midi': midi, 'a4Hz': a4, 'renderedHz': actual, 'centsError': error})
    (directory / 'report.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
    worst = max(report, key=lambda r: abs(r['centsError']))
    print(f'{len(report)} offline renders; worst: {worst}')
    if abs(worst['centsError']) > 3:
        raise SystemExit('Offline tuning error exceeds 3 cents')


if __name__ == '__main__':
    main()
