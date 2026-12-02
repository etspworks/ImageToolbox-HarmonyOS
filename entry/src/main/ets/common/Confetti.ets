// Port of core/ui/utils/confetti (Particles + ConfettiHostState) and of the parts of the konfetti library
// (nl.dionsegijn.konfetti: Party, Emitter, Confetti physics) they use. The library itself is not in the source tree:
// its model is rebuilt here - per-frame physics at 60 fps units: acceleration = gravity 0.02 / mass each frame,
// velocity += acceleration * density, velocity *= damping, location += velocity * density; particles live
// timeToLive ms, then fade out; 2D/3D rotation.
import { appSettings } from './Settings';
import { blendArgb } from './Theme';

export const K_CONFETTI_ENABLED = 'CONFETTI_ENABLED';
export const K_CONFETTI_TYPE = 'CONFETTI_TYPE';
export const K_CONFETTI_HARMONIZER = 'CONFETTI_HARMONIZER';
export const K_CONFETTI_LEVEL = 'CONFETTI_HARMONIZATION_LEVEL';

// Angle of konfetti (degrees, screen coordinates)
const ANGLE_RIGHT = 0;
const ANGLE_BOTTOM = 90;
const ANGLE_LEFT = 180;
const ANGLE_TOP = 270;

// Shape: 0 square, 1 circle, 2 rectangle(0.2), 3 the launcher icon (Type.Toolbox)
export const SHAPE_SQUARE = 0;
export const SHAPE_CIRCLE = 1;
export const SHAPE_RECT = 2;
export const SHAPE_ICON = 3;

const DEFAULT_COLORS: string[] = [
  '#FFFCE18A', '#FF009688', '#FFF4306D', '#FFB48DEF', '#FF95FF82', '#FF82ECFF', '#FFFF9800', '#FF0E008A'
];
const DEFAULT_SHAPES: number[] = [SHAPE_SQUARE, SHAPE_CIRCLE, SHAPE_RECT];
const SPEED_CALIBRATION = 0.7;
// Size.SMALL / MEDIUM / LARGE (dp)
const SIZES: number[] = [6, 8, 10];

export class Party {
  speed: number = 30;
  maxSpeed: number = 0;
  damping: number = 0.9;
  angle: number = 0;
  spread: number = 360;
  timeToLive: number = 2000;
  delay: number = 0;
  // Emitter(duration).max(n) / perSecond(n)
  emitDuration: number = 0;
  emitCount: number = 0;
  x: number = 0.5;
  y: number = 0.5;
  // Position.Relative(..).between(Position.Relative(x2, y2)); -1 = a single point
  x2: number = -1;
  y2: number = -1;
  shapes: number[] = DEFAULT_SHAPES;
  colors: string[] = DEFAULT_COLORS;

  copy(): Party {
    const p = new Party();
    p.speed = this.speed;
    p.maxSpeed = this.maxSpeed;
    p.damping = this.damping;
    p.angle = this.angle;
    p.spread = this.spread;
    p.timeToLive = this.timeToLive;
    p.delay = this.delay;
    p.emitDuration = this.emitDuration;
    p.emitCount = this.emitCount;
    p.x = this.x;
    p.y = this.y;
    p.x2 = this.x2;
    p.y2 = this.y2;
    p.shapes = this.shapes;
    p.colors = this.colors;
    return p;
  }
}

function party(colors: string[], init: (p: Party) => void): Party {
  const p = new Party();
  p.colors = colors;
  init(p);
  return p;
}

function rnd(a: number, b: number): number {
  return a + Math.random() * (b - a);
}

// Particles.festive
function festive(c: string[], xPos: number = 0.5, yPos: number = 1.0, angle: number = ANGLE_TOP,
  duration: number = 500, delay: number = 0, spread: number = 45): Party[] {
  const base = party(c, (p: Party) => {
    p.speed = 30;
    p.maxSpeed = 50;
    p.damping = 0.9;
    p.angle = angle;
    p.spread = spread;
    p.delay = delay;
    p.timeToLive = 3000;
    p.emitDuration = duration;
    p.emitCount = 30;
    p.x = xPos;
    p.y = yPos;
  });
  const a = base.copy();
  a.speed = 55;
  a.maxSpeed = 65;
  a.spread = Math.round(spread * 0.22);
  a.emitCount = 10;
  const b = base.copy();
  b.speed = 50;
  b.maxSpeed = 60;
  b.spread = Math.round(spread * 2.67);
  b.emitCount = 40;
  const d = base.copy();
  d.speed = 65;
  d.maxSpeed = 80;
  d.spread = Math.round(spread * 0.22);
  d.emitCount = 10;
  return [base, a, b, d];
}

function defaultParties(c: string[]): Party[] {
  return [
    party(c, (p: Party) => {
      p.speed = 0;
      p.maxSpeed = 15;
      p.angle = ANGLE_BOTTOM;
      p.spread = 360;
      p.emitDuration = 2000;
      p.emitCount = 200;
      p.x = 0;
      p.y = 0;
      p.x2 = 1;
      p.y2 = 0;
    }),
    party(c, (p: Party) => {
      p.speed = 10;
      p.maxSpeed = 30;
      p.angle = ANGLE_RIGHT - 45;
      p.spread = 60;
      p.emitDuration = 2000;
      p.emitCount = 200;
      p.x = 0;
      p.y = 1;
    }),
    party(c, (p: Party) => {
      p.speed = 10;
      p.maxSpeed = 30;
      p.angle = ANGLE_RIGHT - 135;
      p.spread = 60;
      p.emitDuration = 2000;
      p.emitCount = 200;
      p.x = 1;
      p.y = 1;
    })
  ];
}

function explode(c: string[], shapes: number[] = DEFAULT_SHAPES, initialDelay: number = 0): Party[] {
  const base = party(c, (p: Party) => {
    p.speed = 0;
    p.maxSpeed = 30;
    p.spread = 360;
    p.shapes = shapes;
    p.timeToLive = 3000;
    p.emitDuration = 200;
    p.emitCount = 100;
  });
  const pts: number[][] = [
    [rnd(0, 0.3), rnd(0, 0.5)], [rnd(0, 0.3), rnd(0.5, 1)], [rnd(0.3, 0.7), rnd(0, 1)],
    [rnd(0.7, 1), rnd(0, 0.5)], [rnd(0.7, 1), rnd(0.5, 1)]
  ];
  return pts.map((xy: number[], i: number) => {
    const p = base.copy();
    p.x = xy[0];
    p.y = xy[1];
    p.delay = initialDelay + i * 200;
    return p;
  });
}

function rain(c: string[]): Party[] {
  const base = party(c, (p: Party) => {
    p.speed = 10;
    p.maxSpeed = 30;
    p.emitDuration = 2000;
    p.emitCount = 200;
  });
  const a = base.copy();
  a.angle = 45;
  a.x = 0;
  a.y = 0;
  a.spread = 90;
  const b = base.copy();
  b.angle = 90;
  b.x = 0.5;
  b.y = 0;
  b.spread = 360;
  const d = base.copy();
  d.angle = 135;
  d.x = 1;
  d.y = 0;
  d.spread = 90;
  return [a, b, d];
}

// Particles.Type: Default, Festive, Explode, Rain, Side, Corners, Toolbox
export function buildParties(type: number, harmonizer: string, level: number): Party[] {
  // List<Color>.mapToPrimary: blend(primary opaque, primary.alpha)
  const c = DEFAULT_COLORS.map((col: string) => blendArgb(col, harmonizer, level));
  switch (type) {
    case 1:
      return festive(c, 0.2).concat(festive(c, 0.8));
    case 2:
      return explode(c);
    case 3:
      return rain(c);
    case 4:
      return festive(c, 0, 0, ANGLE_RIGHT, 1000).concat(festive(c, 1, 0.33, ANGLE_LEFT, 1000, 150))
        .concat(festive(c, 0, 0.66, ANGLE_RIGHT, 1000, 300)).concat(festive(c, 1, 1, ANGLE_LEFT, 1000, 450));
    case 5:
      return festive(c, 0, 0, 45, 1000, 0, 25).concat(festive(c, 1, 0, 135, 1000, 150, 25))
        .concat(festive(c, 0, 1, -45, 1000, 300, 25)).concat(festive(c, 1, 1, 225, 1000, 450, 25));
    case 6:
      return explode(c, [SHAPE_ICON]).concat(explode(c, [SHAPE_ICON], 400));
    default:
      return defaultParties(c);
  }
}

export class Particle {
  x: number = 0;
  y: number = 0;
  vx: number = 0;
  vy: number = 0;
  ax: number = 0;
  ay: number = 0;
  size: number = 8;
  mass: number = 5;
  damping: number = 0.9;
  color: string = '#FFFFFFFF';
  shape: number = 0;
  life: number = 2000;
  alpha: number = 255;
  rotation: number = 0;
  rotation3D: number = 0;
  speed2D: number = 8;
  speed3D: number = 1.5;
}

// one running PartySystem per party
class Emission {
  party: Party;
  emitted: number = 0;
  elapsed: number = 0;

  constructor(p: Party) {
    this.party = p;
  }
}

export class ConfettiSystem {
  particles: Particle[] = [];
  private emissions: Emission[] = [];
  private density: number = 1;

  constructor(parties: Party[], density: number) {
    this.emissions = parties.map((p: Party) => new Emission(p));
    this.density = density;
  }

  private spawn(p: Party, w: number, h: number): Particle {
    const q = new Particle();
    const px = p.x2 >= 0 ? rnd(p.x, p.x2) : p.x;
    const py = p.y2 >= 0 ? rnd(p.y, p.y2) : p.y;
    q.x = px * w;
    q.y = py * h;
    // SPEED_CALIBRATION: the bursts' reach measured against the original on the Android device (the konfetti
    // library is not in the source, so its exact speed units are not known)
    const speed = (p.maxSpeed > p.speed ? rnd(p.speed, p.maxSpeed) : p.speed) * SPEED_CALIBRATION;
    const ang = (p.angle - p.spread / 2 + Math.random() * p.spread) * Math.PI / 180;
    q.vx = Math.cos(ang) * speed;
    q.vy = Math.sin(ang) * speed;
    q.size = SIZES[Math.floor(Math.random() * SIZES.length)] * this.density;
    q.mass = 5 * (1 + rnd(-0.2, 0.2));
    q.damping = p.damping;
    q.color = p.colors[Math.floor(Math.random() * p.colors.length)];
    q.shape = p.shapes[Math.floor(Math.random() * p.shapes.length)];
    q.life = p.timeToLive;
    q.rotation = Math.random() * 360;
    q.rotation3D = Math.random() * Math.PI;
    // Rotation(speed 1, variance 0.5, multiplier2D 8, multiplier3D 1.5)
    q.speed2D = 8 * rnd(0.5, 1.5) * (Math.random() < 0.5 ? -1 : 1);
    q.speed3D = 1.5 * rnd(0.5, 1.5) * 0.06;
    return q;
  }

  // dt in ms; returns false when nothing is left to draw or emit
  step(dt: number, w: number, h: number): boolean {
    let active = false;
    for (const e of this.emissions) {
      const p = e.party;
      e.elapsed += dt;
      const t = e.elapsed - p.delay;
      if (e.emitted < p.emitCount) {
        active = true;
        if (t >= 0) {
          const target = p.emitDuration <= 0 ? p.emitCount :
            Math.min(p.emitCount, Math.ceil(t / p.emitDuration * p.emitCount));
          while (e.emitted < target) {
            this.particles.push(this.spawn(p, w, h));
            e.emitted++;
          }
        }
      }
    }
    const f = dt / (1000 / 60);
    const out: Particle[] = [];
    for (const q of this.particles) {
      if (q.y > h || q.alpha <= 0) {
        continue;
      }
      // applyForce(gravity) each frame; the acceleration is used once and reset (bursts slow down and stay,
      // then fade out - as on Android)
      q.ay = 0.02 / q.mass * f;
      q.vx = (q.vx + q.ax * this.density * f) * Math.pow(q.damping, f);
      q.vy = (q.vy + q.ay * this.density * f) * Math.pow(q.damping, f);
      q.x += q.vx * this.density * f;
      q.y += q.vy * this.density * f;
      q.life -= dt;
      if (q.life <= 0) {
        q.alpha -= 5 * f;
      }
      q.rotation += q.speed2D * f;
      q.rotation3D += q.speed3D * f;
      out.push(q);
    }
    this.particles = out;
    return active || out.length > 0;
  }
}

@ObservedV2
export class ConfettiState {
  @Trace token: number = 0;
  @Trace visible: boolean = false;
  pending: number = 0;
}

export const confettiState: ConfettiState = new ConfettiState();

export function confettiEnabled(): boolean {
  return appSettings.getBool(K_CONFETTI_ENABLED, true);
}

// AppToastHost.showConfetti(): queued behind a running one (ToastHostState), shown only while enabled
export function showConfetti(): void {
  if (!confettiEnabled()) {
    return;
  }
  if (confettiState.visible) {
    confettiState.pending++;
    return;
  }
  confettiState.visible = true;
  confettiState.token++;
}

// AppToastHost.dismissToasts() for the confetti host
export function dismissConfetti(): void {
  confettiState.pending = 0;
  confettiState.visible = false;
}

// settings items: dismissToasts(), change, then showConfetti() 200 ms later
export function showConfettiSoon(): void {
  dismissConfetti();
  setTimeout(() => showConfetti(), 200);
}
