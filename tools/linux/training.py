#!/usr/bin/env python3
"""Makes up C++ files of the kind cafe-recomp writes, for toolchain.sh: its Clang compiles them while it is watched, and is
then built again for what it was seen doing (profile-guided optimisation).

Nothing here comes from the game: functions, registers, numbers and the order of statements are random, always the same for
the same number of files. The forms of the statements are cafe-recomp's own (recomp/src/codegen.cpp), and how often each comes
is a rough guess at compiled C++: loads and stores, address sums, compares with branches, calls, some floating point.

usage: tools/linux/training.py OUT [FILES]
"""
import os
import random
import sys

FUNCTIONS = 260     # in each file, about a shard's
SAVED = range(14, 32)


class Function:
    def __init__(self, rng, name, others):
        self.rng, self.name, self.others = rng, name, others
        self.address = int(name[4:], 16)
        self.lines = []

    def reg(self):
        return self.rng.choice((3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 0, *self.rng.sample(SAVED, 4)))

    def offset(self):
        r = self.rng.random()
        return 4 * self.rng.randrange(0, 24) if r < .7 else 4 * self.rng.randrange(24, 1024) if r < .95 else self.rng.randrange(1, 64)

    def ea(self):
        n = self.offset()
        return f'ctx.r[{self.reg()}]' + (f' + {n}' if n else '')

    def number(self):
        return self.rng.choice((0, 1, 2, 3, 4, 8, 16, 255, self.rng.randrange(1 << 16), self.rng.randrange(1 << 32)))

    def compare(self):
        cr, a = self.rng.choice((0, 0, 0, 0, 1, 5, 6, 7)), self.reg()
        kind = self.rng.random()
        if kind < .4:
            self.lines.append(f'\tppc::cmp_signed(ctx.cr[{cr}], static_cast<int32_t>(ctx.r[{a}]), {self.rng.randrange(0, 40)}, ctx.xer_so);')
        elif kind < .65:
            self.lines.append(f'\tppc::cmp_unsigned(ctx.cr[{cr}], ctx.r[{a}], ctx.r[{self.reg()}], ctx.xer_so);')
        elif kind < .9:
            self.lines.append(f'\tppc::cmp_unsigned(ctx.cr[{cr}], ctx.r[{a}], {self.rng.randrange(0, 256)}, ctx.xer_so);')
        else:
            self.lines.append(f'\tppc::fcmp(ctx.cr[{cr}], ctx.f[{self.freg()}].ps0, ctx.f[{self.freg()}].ps0);')
        return cr

    def freg(self):
        return self.rng.choice((0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 28, 29, 30, 31))

    def call(self):
        back = self.address + 4 * len(self.lines)
        if self.rng.random() < .3:
            self.lines += [f'\tctx.r[12] = PPC_LOAD_U32({self.ea()});', '\tctx.ctr = ctx.r[12];', f'\tctx.lr = 0x{back:08X}u;',
                           '\tPPC_CALL_INDIRECT(ctx.ctr);']
        else:
            self.lines += [f'\tctx.lr = 0x{back:08X}u;', f'\t{self.rng.choice(self.others)}(ctx, base);']
        self.lines.append(f'\tPPC_CHECK_RETURN(0x{back:08X}u);')

    def statement(self):
        r, d, a, b = self.rng.random(), self.reg(), self.reg(), self.reg()
        f, g, h = self.freg(), self.freg(), self.freg()
        sh, mask = self.rng.randrange(32), self.rng.choice((0xFF, 0xFFFF, 0xFFFFFFFC, 0x1, 0x3FFFFFFC, 0xFFFFFFF0))
        forms = (
            (26, f'ctx.r[{d}] = PPC_LOAD_U32({self.ea()});'),
            (12, f'PPC_STORE_U32({self.ea()}, ctx.r[{d}]);'),
            (10, f'ctx.r[{d}] = ctx.r[{a}] + {self.offset()};'),
            (4, f'ctx.r[{d}] = ctx.r[{a}] - {self.offset()};'),
            (9, f'ctx.r[{d}] = ctx.r[{a}];'),
            (7, f'ctx.r[{d}] = 0x{self.number():08X}u;'),
            (4, f'ctx.r[{d}] = ctx.r[{a}] + ctx.r[{b}];'),
            (2, f'ctx.r[{d}] = ctx.r[{a}] - ctx.r[{b}];'),
            (3, f'ctx.r[{d}] = ppc::rotl(ctx.r[{a}], {sh}) & 0x{mask:08X}u;'),
            (1, f'ctx.r[{d}] = (ppc::rotl(ctx.r[{a}], {sh}) & 0x{mask:08X}u) | (ctx.r[{d}] & 0x{mask ^ 0xFFFFFFFF:08X}u);'),
            (1, f'ctx.r[{d}] = ctx.r[{a}] | ctx.r[{b}];'),
            (1, f'ctx.r[{d}] = ctx.r[{a}] & ~ctx.r[{b}];'),
            (1, f'ctx.r[{d}] = ctx.r[{a}] * ctx.r[{b}];'),
            (1, f'ctx.r[{d}] = ppc::sraw(ctx.xer_ca, ctx.r[{a}], {sh});'),
            (1, f'ctx.r[{d}] = static_cast<uint32_t>(std::countl_zero(ctx.r[{a}]));'),
            (2, f'ctx.r[{d}] = PPC_LOAD_U8({self.ea()});'),
            (2, f'PPC_STORE_U8({self.ea()}, static_cast<uint8_t>(ctx.r[{d}]));'),
            (1, f'ctx.r[{d}] = PPC_LOAD_U16({self.ea()});'),
            (1, f'PPC_STORE_U16({self.ea()}, static_cast<uint16_t>(ctx.r[{d}]));'),
            (1, f'{{ const uint32_t ea = ctx.r[{a}] + {self.offset()}; ctx.r[{d}] = PPC_LOAD_U32(ea); ctx.r[{a}] = ea; }}'),
            (1, f'{{ const uint32_t x = ctx.r[{a}]; ctx.r[{d}] = x + 0x{self.number():08X}u; ctx.xer_ca = ctx.r[{d}] < x; }}'),
            (3, f'{{ const uint32_t ea = {self.ea()}; const double v = ppc::load_single(PPC_LOAD_U32(ea)); ctx.f[{f}].ps0 = v; ctx.f[{f}].ps1 = v; }}'),
            (2, f'{{ const uint32_t ea = {self.ea()}; PPC_STORE_U32(ea, ppc::store_single(ctx.f[{f}].ps0)); }}'),
            (1, f'{{ const double v = ppc::round_single(ppc::add(ctx.f[{g}].ps0, ctx.f[{h}].ps0)); ctx.f[{f}].ps0 = v; ctx.f[{f}].ps1 = v; }}'),
            (1, f'{{ const double v = ppc::round_single(ppc::mul(ctx.f[{g}].ps0, ppc::round_25bit(ctx.f[{h}].ps0))); ctx.f[{f}].ps0 = v; ctx.f[{f}].ps1 = v; }}'),
            (1, f'{{ const double v = ppc::madd<true, false>(ctx.f[{g}].ps0, ctx.f[{h}].ps0, ctx.f[{f}].ps0); ctx.f[{f}].ps0 = v; ctx.f[{f}].ps1 = v; }}'),
            (1, f'ctx.f[{f}].ps0 = ctx.f[{g}].ps0;'),
        )
        at = r * sum(w for w, _ in forms)
        for weight, text in forms:
            at -= weight
            if at < 0:
                self.lines.append('\t' + text)
                return

    def text(self):
        rng = self.rng
        blocks = max(1, int(rng.lognormvariate(2.2, 1.1)))
        blocks = min(blocks, 400)
        saved = rng.randrange(14, 32)
        frame = 8 * rng.randrange(2, 20) + 4 * (32 - saved)
        self.lines += [f'\t{{ const uint32_t ea = ctx.r[1] - {frame}; PPC_STORE_U32(ea, ctx.r[1]); ctx.r[1] = ea; }}', '\tctx.r[0] = ctx.lr;',
                       f'\tPPC_STORE_U32(ctx.r[1] + {frame + 4}, ctx.r[0]);']
        self.lines += [f'\tPPC_STORE_U32(ctx.r[1] + {8 + 4 * (n - saved)}, ctx.r[{n}]);' for n in range(saved, 32)]
        for block in range(blocks):
            self.lines.append(f'loc_{block}:')
            for _ in range(rng.randrange(1, 14)):
                self.statement()
            if rng.random() < .45:
                self.call()
            if rng.random() < .8:
                cr = self.compare()
                near = block + rng.randrange(-4, 9) if rng.random() < .9 else rng.randrange(blocks)
                to = f'loc_{min(max(near, 0), blocks)}'
                self.lines.append(f"\tif ({rng.choice(('', '!'))}ctx.cr[{cr}].{rng.choice(('eq', 'eq', 'eq', 'lt', 'gt'))}) {{ goto {to}; }}")
            elif rng.random() < .5:
                self.lines.append(f'\tgoto loc_{min(block + rng.randrange(1, 6), blocks)};')
        self.lines.append(f'loc_{blocks}:')
        self.lines += [f'\tctx.r[{n}] = PPC_LOAD_U32(ctx.r[1] + {8 + 4 * (n - saved)});' for n in range(saved, 32)]
        self.lines += [f'\tctx.r[0] = PPC_LOAD_U32(ctx.r[1] + {frame + 4});', '\tctx.lr = ctx.r[0];', f'\tctx.r[1] = ctx.r[1] + {frame};', '\treturn;']
        return f'PPC_FUNC({self.name}_orig) {{\n' + '\n'.join(self.lines) + '\n}\n'


def main():
    out, files = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 24
    os.makedirs(out, exist_ok=True)
    for number in range(files):
        rng = random.Random(number)
        names = [f'sub_{0x02000000 + 0x200000 * number + 0x1000 * n:08X}' for n in range(FUNCTIONS)]
        elsewhere = [f'sub_{0x0A000000 + 0x100 * rng.randrange(1 << 16):08X}' for _ in range(120)]
        elsewhere = sorted(set(elsewhere))
        with open(os.path.join(out, f'training_{number:02}.cpp'), 'w', encoding='ascii') as f:
            f.write('#include "cafe/ppc_ops.h"\n\nnamespace ppc = ::cafe::ppc;\n\n')
            f.writelines(f'PPC_FUNC({n}_orig);\nPPC_WEAK_ALIAS({n});\n' for n in names)
            f.writelines(f'PPC_FUNC({n});\n' for n in elsewhere)
            for name in names:
                f.write('\n' + Function(rng, name, names + elsewhere).text())


if __name__ == '__main__':
    main()
