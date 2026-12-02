// Port of the math evaluator the source's CalculatorDialog uses (com.github.keelar.exprk Expressions().eval):
// numbers, + - * / % ^ (right associative), unary +/-, parentheses, constants pi / e and the exprk functions
// abs, sum, floor, ceil, round(x[, scale]), min, max, if(cond, a, b), sqrt-free like exprk (pow via ^).
// Comparison / logic operators (== != < <= > >= && ||) evaluate to 1 / 0 as in exprk. Errors throw
// ExpressionError with exprk's messages.
export class ExpressionError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ExpressionException';
  }
}

class Parser {
  private s: string;
  private i: number = 0;

  constructor(s: string) {
    this.s = s;
  }

  private peek(): string {
    return this.i < this.s.length ? this.s.charAt(this.i) : '';
  }

  private eat(tok: string): boolean {
    if (this.s.startsWith(tok, this.i)) {
      this.i += tok.length;
      return true;
    }
    return false;
  }

  parse(): number {
    if (this.s.length === 0) {
      throw new ExpressionError('Expected expression');
    }
    const v = this.or();
    if (this.i < this.s.length) {
      throw new ExpressionError(`Unexpected character '${this.peek()}' at position ${this.i}`);
    }
    return v;
  }

  private or(): number {
    let v = this.and();
    while (this.eat('||')) {
      const r = this.and();
      v = (v !== 0 || r !== 0) ? 1 : 0;
    }
    return v;
  }

  private and(): number {
    let v = this.equality();
    while (this.eat('&&')) {
      const r = this.equality();
      v = (v !== 0 && r !== 0) ? 1 : 0;
    }
    return v;
  }

  private equality(): number {
    let v = this.comparison();
    for (;;) {
      if (this.eat('==')) {
        v = v === this.comparison() ? 1 : 0;
      } else if (this.eat('!=')) {
        v = v !== this.comparison() ? 1 : 0;
      } else {
        return v;
      }
    }
  }

  private comparison(): number {
    let v = this.additive();
    for (;;) {
      if (this.eat('<=')) {
        v = v <= this.additive() ? 1 : 0;
      } else if (this.eat('>=')) {
        v = v >= this.additive() ? 1 : 0;
      } else if (this.eat('<')) {
        v = v < this.additive() ? 1 : 0;
      } else if (this.eat('>')) {
        v = v > this.additive() ? 1 : 0;
      } else {
        return v;
      }
    }
  }

  private additive(): number {
    let v = this.multiplicative();
    for (;;) {
      if (this.eat('+')) {
        v += this.multiplicative();
      } else if (this.eat('-')) {
        v -= this.multiplicative();
      } else {
        return v;
      }
    }
  }

  private multiplicative(): number {
    let v = this.unary();
    for (;;) {
      if (this.eat('*')) {
        v *= this.unary();
      } else if (this.eat('/')) {
        const d = this.unary();
        if (d === 0) {
          throw new ExpressionError('Division by zero');
        }
        v /= d;
      } else if (this.eat('%')) {
        const d = this.unary();
        if (d === 0) {
          throw new ExpressionError('Division by zero');
        }
        v %= d;
      } else {
        return v;
      }
    }
  }

  private unary(): number {
    if (this.eat('-')) {
      return -this.unary();
    }
    if (this.eat('+')) {
      return this.unary();
    }
    return this.power();
  }

  private power(): number {
    const base = this.primary();
    if (this.eat('^')) {
      return Math.pow(base, this.unary());
    }
    return base;
  }

  private args(): number[] {
    const res: number[] = [];
    if (this.eat(')')) {
      return res;
    }
    for (;;) {
      res.push(this.or());
      if (this.eat(')')) {
        return res;
      }
      if (!this.eat(',')) {
        throw new ExpressionError(`Expected ',' or ')' at position ${this.i}`);
      }
    }
  }

  private primary(): number {
    if (this.eat('(')) {
      const v = this.or();
      if (!this.eat(')')) {
        throw new ExpressionError(`Expected ')' at position ${this.i}`);
      }
      return v;
    }
    const c = this.peek();
    if ((c >= '0' && c <= '9') || c === '.') {
      const start = this.i;
      while (this.i < this.s.length && /[0-9.]/.test(this.s.charAt(this.i))) {
        this.i++;
      }
      if (this.i < this.s.length && /[eE]/.test(this.s.charAt(this.i))) {
        const save = this.i;
        this.i++;
        if (this.peek() === '+' || this.peek() === '-') {
          this.i++;
        }
        if (/[0-9]/.test(this.peek())) {
          while (/[0-9]/.test(this.peek())) {
            this.i++;
          }
        } else {
          this.i = save;
        }
      }
      const n = Number(this.s.substring(start, this.i));
      if (Number.isNaN(n)) {
        throw new ExpressionError(`Invalid number '${this.s.substring(start, this.i)}'`);
      }
      return n;
    }
    if (/[A-Za-z_]/.test(c)) {
      const start = this.i;
      while (/[A-Za-z0-9_]/.test(this.peek())) {
        this.i++;
      }
      const name = this.s.substring(start, this.i).toLowerCase();
      if (this.eat('(')) {
        return this.call(name, this.args());
      }
      if (name === 'pi') {
        return Math.PI;
      }
      if (name === 'e') {
        return Math.E;
      }
      throw new ExpressionError(`Undefined variable '${name}'`);
    }
    if (c.length === 0) {
      throw new ExpressionError('Expected expression');
    }
    throw new ExpressionError(`Unexpected character '${c}' at position ${this.i}`);
  }

  private call(name: string, a: number[]): number {
    const need = (n: number) => {
      if (a.length < n) {
        throw new ExpressionError(`${name} requires at least ${n} argument(s)`);
      }
    };
    switch (name) {
      case 'abs':
        need(1);
        return Math.abs(a[0]);
      case 'sum':
        return a.reduce((s: number, x: number) => s + x, 0);
      case 'floor':
        need(1);
        return Math.floor(a[0]);
      case 'ceil':
        need(1);
        return Math.ceil(a[0]);
      case 'round': {
        need(1);
        const scale = a.length > 1 ? Math.trunc(a[1]) : 0;
        const f = Math.pow(10, scale);
        // RoundingMode.HALF_UP
        return Math.sign(a[0]) * Math.round(Math.abs(a[0]) * f) / f;
      }
      case 'min':
        need(1);
        return Math.min(...a);
      case 'max':
        need(1);
        return Math.max(...a);
      case 'if':
        need(3);
        return a[0] !== 0 ? a[1] : a[2];
      default:
        throw new ExpressionError(`Undefined function '${name}'`);
    }
  }
}

export function evalExpression(expr: string): number {
  return new Parser(expr.replace(/\s+/g, '')).parse();
}
