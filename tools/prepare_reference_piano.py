"""Build a small replaceable Salamander bank. Requires ffmpeg and numpy.

Run from the repository root: python tools/prepare_reference_piano.py
Source downloads and reports stay in ignored build/, only the compact bank ships.
"""
import concurrent.futures
import hashlib
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'build/piano_tools'))
import numpy as np

# Pin the redistribution, not a moving branch. Updated only after a source review.
COMMIT = 'efd8296360f9526e379bfbe5c1698ff54d6a1d34'
BASE = f'https://raw.githubusercontent.com/Tonejs/audio/{COMMIT}/salamander/'
CACHE = ROOT / 'build/piano_source'
OUT = ROOT / 'assets/audio/reference_piano'
RATE = 32000
DURATION = 2.8


def fetch(url, path):
    if not path.exists():
        with urllib.request.urlopen(url, timeout=60) as response:
            path.write_bytes(response.read())
    return path


def run(*args):
    return subprocess.run(args, check=True, capture_output=True).stdout


def measure(path, nominal):
    raw = run('ffmpeg', '-v', 'error', '-i', str(path), '-ac', '1',
              '-ar', str(RATE), '-f', 'f32le', '-')
    samples = np.frombuffer(raw, dtype='<f4')
    # Skip the hammer transient and fit the fundamental near the expected note.
    segment = samples[int(.15 * RATE):int(1.5 * RATE)].astype(np.float64)
    segment -= segment.mean()
    if nominal < 200:
        # Low piano fundamentals may be almost absent. A spectral maximum near
        # the first harmonic then follows room noise, not the perceived pitch.
        # Use the full harmonic waveform's YIN period instead.
        length = len(segment)
        fft_size = 1 << (2 * length - 1).bit_length()
        transformed = np.fft.rfft(segment, n=fft_size)
        correlation = np.fft.irfft(transformed * np.conj(transformed), n=fft_size)
        energy = np.concatenate(([0.0], np.cumsum(segment * segment)))
        first_lag = int(RATE / (nominal * 2 ** (2 / 12)))
        last_lag = int(RATE / (nominal * 2 ** (-2 / 12)))
        lags = np.arange(1, last_lag + 2)
        difference = np.maximum(0, energy[length - lags] + energy[length] - energy[lags]
                                - 2 * correlation[lags])
        normalized = difference * lags / np.maximum(np.cumsum(difference), 1e-15)
        selected = first_lag + int(np.argmin(normalized[first_lag - 1:last_lag]))
        if normalized[selected - 1] > .25 or selected in (first_lag, last_lag):
            raise ValueError(f'No reliable harmonic period in {path.name}')
        a, b, c = normalized[selected - 2:selected + 1]
        offset = .5 * (a - c) / (a - 2 * b + c)
        return float(RATE / (selected + offset))
    segment *= np.hanning(len(segment))
    nfft = 1 << (len(segment) * 4 - 1).bit_length()
    spectrum = np.abs(np.fft.rfft(segment, n=nfft))
    # The acoustic piano uses stretched tuning, especially at its extreme keys.
    low = max(1, int(nominal * 2 ** (-2 / 12) * nfft / RATE))
    high = min(len(spectrum) - 2, int(nominal * 2 ** (2 / 12) * nfft / RATE))
    peak = low + int(np.argmax(spectrum[low:high + 1]))
    if peak <= low + 1 or peak >= high - 1:
        raise ValueError(f'No reliable fundamental in {path.name}')
    a, b, c = np.log(np.maximum(spectrum[peak - 1:peak + 2], 1e-12))
    offset = .5 * (a - c) / (a - 2 * b + c)
    return float((peak + offset) * RATE / nfft)


def main():
    CACHE.mkdir(parents=True, exist_ok=True)
    (OUT / 'samples').mkdir(parents=True, exist_ok=True)
    names = [(21, 'A0')]
    for octave in range(1, 8):
        for semitone, note in [(0, 'C'), (3, 'Ds'), (6, 'Fs'), (9, 'A')]:
            names.append((12 * (octave + 1) + semitone, f'{note}{octave}'))
    names.append((108, 'C8'))
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
        list(executor.map(lambda item: fetch(BASE + item[1] + '.ogg',
                                             CACHE / (item[1] + '.ogg')), names))
    source_readme = fetch(BASE + 'README', CACHE / 'README')
    shutil.copyfile(source_readme, OUT / 'SOURCE.txt')
    license_path = fetch('https://raw.githubusercontent.com/sfzinstruments/SalamanderGrandPiano/master/LICENSE',
                         CACHE / 'CC-BY-3.0.txt')
    shutil.copyfile(license_path, OUT / 'LICENSE.txt')
    entries, report = [], []
    for midi, name in names:
        source = CACHE / f'{name}.ogg'
        output = OUT / 'samples' / f'{name}.ogg'
        # Preserve relative loudness. No per-note peak normalization.
        run('ffmpeg', '-v', 'error', '-y', '-i', str(source), '-t', str(DURATION),
            '-af', 'afade=t=out:st=2.35:d=0.45', '-ac', '1', '-ar', str(RATE),
            '-c:a', 'libvorbis', '-q:a', '2', str(output))
        nominal = 440 * 2 ** ((midi - 69) / 12)
        frequency = measure(output, nominal)
        entries.append({'midi': midi, 'frequencyHz': round(frequency, 6),
                        'asset': f'assets/audio/reference_piano/samples/{name}.ogg'})
        report.append({'midi': midi, 'name': name, 'frequencyHz': frequency,
                       'correctionCents': 1200 * math.log2(nominal / frequency),
                       'sourceSha256': hashlib.sha256(source.read_bytes()).hexdigest(),
                       'outputSha256': hashlib.sha256(output.read_bytes()).hexdigest(),
                       'bytes': output.stat().st_size})
    bank = {'version': 1, 'id': 'salamander-compact-v1',
            'name': 'Salamander Grand Piano — compact reference bank',
            'licenseAsset': 'assets/audio/reference_piano/LICENSE.txt',
            'attribution': 'Salamander Grand Piano by Alexander Holm. CC BY 3.0.\n'
                'https://creativecommons.org/licenses/by/3.0/\n'
                'Original: https://archive.org/details/SalamanderGrandPianoV3\n'
                f'Sample redistribution: https://github.com/Tonejs/audio/tree/{COMMIT}/salamander\n'
                'Modified for 练琴乐时: selected samples, mono 32 kHz, 2.8-second tails, '
                'fade-out, Vorbis recompression, measured tuning metadata. '
                'Adjacent notes use nearest-sample playback-rate adjustment.\n'
                '精简版：选取部分采样，转单声道、缩短尾音、淡出并重新编码，播放时校准音高。',
            'samples': entries}
    (OUT / 'bank.json').write_text(json.dumps(bank, ensure_ascii=False, indent=2) + '\n',
                                   encoding='utf-8')
    (CACHE / 'report.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    total = sum(p.stat().st_size for p in OUT.rglob('*') if p.is_file())
    print(f'{len(entries)} samples; complete bank {total:,} bytes ({total / 1048576:.3f} MiB)')
    if total > 1048576:
        raise SystemExit('Reference bank exceeds the 1 MiB asset budget')


if __name__ == '__main__':
    main()
