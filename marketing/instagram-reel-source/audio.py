# Original 30 s soundtrack for the Hearth Reel, synthesized from scratch (no samples, no licensed music).
import numpy as np, wave, sys
SR = 44100; DUR = 30.0; N = int(SR * DUR)
rng = np.random.default_rng(7)
L = np.zeros(N); R = np.zeros(N)

def add(sig, t0, gain=1.0, pan=0.0):
    i = int(t0 * SR)
    if i >= N: return
    sig = sig[: N - i]
    l = np.cos((pan + 1) * np.pi / 4); r = np.sin((pan + 1) * np.pi / 4)
    L[i:i + len(sig)] += sig * gain * l * 1.414
    R[i:i + len(sig)] += sig * gain * r * 1.414

def tt(d): return np.arange(int(d * SR)) / SR
def midi(m): return 440 * 2 ** ((m - 69) / 12)

def band(sig, lo, hi):
    f = np.fft.rfft(sig); fr = np.fft.rfftfreq(len(sig), 1 / SR)
    f[(fr < lo) | (fr > hi)] = 0
    return np.fft.irfft(f, len(sig))

# ---- instruments ----
def kick():
    t = tt(.45); ph = 2 * np.pi * np.cumsum(48 + 110 * np.exp(-t * 32)) / SR
    return np.sin(ph) * np.exp(-t * 7.5) + .25 * rng.standard_normal(len(t)) * np.exp(-t * 300)
def clap():
    t = tt(.3); n = band(rng.standard_normal(len(t)), 900, 5000); e = np.exp(-t * 22)
    for d in (.0, .012, .024): e += np.where(t >= d, np.exp(-(t - d) * 180), 0) * .6
    return n * e * .5
def hat(open_=False):
    t = tt(.25 if open_ else .06); n = band(rng.standard_normal(len(t)), 7000, 16000)
    return n * np.exp(-t * (18 if open_ else 90)) * .55
def saw(f, t, H=14, bright=1.0):
    s = np.zeros(len(t))
    for k in range(1, H + 1):
        if f * k > 15000: break
        s += np.sin(2 * np.pi * f * k * t) / k / (1 + (k / (3 + 6 * bright)) ** 2)
    return s
def pad(notes, d, bright=.6):
    t = tt(d); s = np.zeros(len(t))
    for m in notes:
        for det in (-.12, .12): s += saw(midi(m + det), t, 12, bright)
    env = np.minimum(1, t / .35) * np.minimum(1, (d - t) / .4)
    return s * env / len(notes) * .5
def pluck(m, d=.35):
    t = tt(d); f = midi(m)
    s = sum(np.sin(2 * np.pi * f * k * t) / k ** 1.6 for k in (1, 2, 3, 4, 5))
    return s * np.exp(-t * 9) * .5
def bass(m, d):
    t = tt(d); f = midi(m)
    s = np.sin(2 * np.pi * f * t) + .35 * np.sin(4 * np.pi * f * t) + .12 * saw(f, t, 6, .2)
    return s * np.minimum(1, t / .01) * np.exp(-t * 2.2) * np.minimum(1, (d - t) / .03) * .8
def pop(f0=700, f1=1300, d=.09):
    t = tt(d); ph = 2 * np.pi * np.cumsum(np.linspace(f0, f1, len(t))) / SR
    return np.sin(ph) * np.exp(-t * 45) * .7
def tick():
    t = tt(.02); return np.sin(2 * np.pi * 2600 * t) * np.exp(-t * 300) * .5
def whoosh(d=.7, lo=300, hi=3000):
    t = tt(d); n = band(rng.standard_normal(len(t)), lo, hi)
    return n * np.sin(np.pi * t / d) ** 2 * .5
def stamp_hit():
    t = tt(.9); low = np.sin(2 * np.pi * np.cumsum(70 * np.exp(-t * 3) + 30) / SR) * np.exp(-t * 5)
    crack = band(rng.standard_normal(len(t)), 200, 4000) * np.exp(-t * 28)
    return low * 1.1 + crack * .9
def chime(m):
    t = tt(1.6); f = midi(m)
    return (np.sin(2*np.pi*f*t)*np.exp(-t*2.5) + .4*np.sin(2*np.pi*f*2.76*t)*np.exp(-t*4) + .2*np.sin(2*np.pi*f*5.4*t)*np.exp(-t*7)) * .35
def riser(d):
    t = tt(d); f = 180 * (6 ** (t / d)); s = np.sin(2 * np.pi * np.cumsum(f) / SR) * .25
    n = band(rng.standard_normal(len(t)), 2000, 12000) * .35
    return (s + n) * (t / d) ** 2

# ---- part 1: tension (0 – 6.85) ----
add(pad([45, 48, 52], 6.9, .25), 0, .55)               # dark A minor drone
for i in range(int(6.8 / .25)):                         # clock-like ticking hats
    add(hat(), i * .25, .18 if i % 2 else .3, .3)
for i in range(int(6.8 / 1.0)):                         # heartbeat
    add(kick() * .5, i * 1.0, .45); add(kick() * .3, i * 1.0 + .22, .35)
add(pop(900, 1500), .35, .8, .3)                        # message sent
for k in range(4): add(tick(), .9 + k * .11, .5, -.3)   # typing
add(pop(600, 900), 1.35, .8, -.3); add(pop(600, 900), 1.85, .8, -.3)
add(stamp_hit(), 2.45, 1.0)                             # SCAM
cnt = np.linspace(0, 1, 18) ** .6                       # fee counter ticks
for k, c in enumerate(cnt): add(tick(), 3.55 + c * 1.15, .6, .2 if k % 2 else -.2)
add(whoosh(.35, 1500, 8000), 4.95, .7)                  # strike-through
add(pop(500, 1100, .12), 5.3, .9)                       # "Not on Hearth."
add(riser(1.7), 5.15, .9)
add(whoosh(.8, 300, 4000), 5.8, .8)                     # coral wipe

# ---- part 2: groove (6.85 – 29.4), 120 BPM, Fmaj7 – G – Em7 – Am ----
T0 = 6.85; B = .5; BAR = 2.0; END = 29.35
prog = [([53, 57, 60, 64], 41), ([55, 59, 62, 67], 43), ([52, 55, 59, 62], 40), ([57, 60, 64, 67], 45)]
nbars = int(np.ceil((END - T0) / BAR))
duck = np.ones(N)
for b in range(nbars):
    t0 = T0 + b * BAR; notes, root = prog[b % 4]
    add(pad(notes, BAR + .05, .7), t0, .45)
    for q in range(4):
        tb = t0 + q * B
        if tb >= END: break
        add(kick(), tb, .95)
        i = int(tb * SR); n = int(.22 * SR); duck[i:i + n] = np.minimum(duck[i:i + n], .35 + .65 * np.linspace(0, 1, len(duck[i:i + n])))
        if q in (1, 3): add(clap(), tb, .55)
        add(hat(), tb + B / 2, .35, .25); add(hat(), tb + B / 4, .15, -.25); add(hat(), tb + 3 * B / 4, .15, -.25)
        if q == 3: add(hat(True), tb + B / 2, .12, .3)
    for e in range(8):                                   # bass on 8ths
        tb = t0 + e * B / 2
        if tb >= END: break
        add(bass(root + (12 if e in (3, 7) else 0), B / 2 * .9), tb, .55)
    if b >= 1:                                           # arp joins after the first bar
        arp = [notes[0] + 12, notes[1] + 12, notes[2] + 12, notes[3] + 12, notes[2] + 12, notes[1] + 12, notes[0] + 24, notes[2] + 12]
        for e, m in enumerate(arp):
            tb = t0 + e * B / 2
            if tb >= END: break
            add(pluck(m), tb, .22, -.35); add(pluck(m), tb + .375, .08, .45)   # with an echo
# sidechain the pads/bass under the kick (approximation: duck the whole bed, kicks re-added on top)
L *= duck; R *= duck
for b in range(nbars):
    for q in range(4):
        tb = T0 + b * BAR + q * B
        if tb < END: add(kick(), tb, .55)

# ---- sound effects over the groove ----
for t in (9.2, 14.8, 25.0): add(whoosh(.6, 400, 5000), t - .3, .55)
add(whoosh(.9, 200, 3000), 20.45, .55)                  # phone slides in
add(chime(76), 12.8, .7); add(pop(700, 1400), 13.55, .8)  # your place / $0 broker fee
for k in range(3): add(pop(650, 1200), 15.4 + k * .35, .6)
for k in range(5): add(pop(800 + k * 60, 1500 + k * 80, .08), 16.8 + k * .14, .55, (-1) ** k * .3)
add(chime(79), 18.7, .6); add(whoosh(.4, 600, 4000), 19.05, .4)
add(tick(), 25.62, 1.0); add(pop(400, 700, .1), 25.62, .6)   # tap Report
add(stamp_hit(), 26.05, .9)                             # REMOVED
add(pop(700, 1200), 26.6, .5)
add(whoosh(.8, 300, 4000), 27.15, .7)
add(pop(600, 1300, .12), 27.65, .8); add(chime(84), 28.5, .6)
add(pad([48, 55, 59, 62, 64], 1.0 + DUR - END, .8), END - .05, .5)   # final Cmaj9 rings out

# ---- master ----
mix = np.stack([L, R], 1)
fade = np.ones(N); fl = int(.7 * SR); fade[-fl:] = np.linspace(1, 0, fl) ** 1.5
mix *= fade[:, None]
mix = np.tanh(mix / (np.abs(mix).max() * .55)) * .9    # gentle saturation / limiting
pcm = (mix * 32767).astype(np.int16)
with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())
print('ok', pcm.shape)
