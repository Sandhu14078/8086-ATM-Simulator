"""Load a real DOS MZ executable into Unicorn and supply the BIOS calls used by the ATM."""

import struct
from collections import deque

from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR
from unicorn import x86_const


class Machine:
    def __init__(self, binary, video=(3, 0, 0x0607, 0x0804)):
        self.cpu = Uc(UC_ARCH_X86, UC_MODE_16)
        self.cpu.mem_map(0, 1 << 20)
        self.keys = deque()
        self.mode, self.page, self.shape, self.pos = video
        self.screen = []
        self.bells = 0
        self.saw_processing = False
        self.exited = False
        self.waiting = False
        self.code = None
        self.reg_ids = {
            n: getattr(x86_const, "UC_X86_REG_" + n.upper())
            for n in "ax ah al bh bl cx ch cl dx dh dl cs ip ss sp ds es bp".split()
        }
        header = struct.unpack_from("<14H", binary)
        sig, tail, pages, relocations, paragraphs = header[:5]
        assert sig == 0x5A4D
        size = (pages - 1) * 512 + (tail or 512)
        assert size == len(binary)
        load_seg = 0x1010
        image = bytearray(binary[paragraphs * 16 : size])
        for i in range(relocations):
            off, seg = struct.unpack_from("<HH", binary, header[12] + 4 * i)
            site = seg * 16 + off
            (old,) = struct.unpack_from("<H", image, site)
            struct.pack_into("<H", image, site, (old + load_seg) & 65535)
        # Locate the data section independently of DS paragraph rounding.
        anchor = b"Demo checking account\0"
        assert image.count(anchor) == 1
        # The account label follows the balance word and four PIN bytes.
        self.data_base = load_seg * 16 + image.index(anchor) - 6
        # Skip the two zero-terminated labels and the PIN, confirmation
        # and amount buffers. Display edits need not change the test offsets.
        after_labels = image.index(b"\0", image.index(anchor) + len(anchor)) + 1
        self.tries_address = load_seg * 16 + after_labels + 4 + 4 + 5
        self.cpu.mem_write(load_seg * 16, bytes(image))
        for reg, val in {
            "cs": load_seg + header[11],
            "ip": header[10],
            "ss": load_seg + header[7],
            "sp": header[8],
            "ds": load_seg - 16,
            "es": load_seg - 16,
        }.items():
            self.reg(reg, val)
        self.initial_sp = header[8]
        self.cpu.hook_add(UC_HOOK_INTR, self.interrupt)

    def reg(self, name, value=None):
        if value is not None:
            self.cpu.reg_write(self.reg_ids[name], value)
        return self.cpu.reg_read(self.reg_ids[name])

    def data(self, offset, length):
        return bytes(self.cpu.mem_read(self.data_base + offset, length))

    @property
    def balance(self):
        return int.from_bytes(self.data(0, 2), "little")

    @property
    def pin(self):
        return self.data(2, 4).decode("ascii")

    @property
    def tries_left(self):
        return self.cpu.mem_read(self.tries_address, 1)[0]

    def rows(self):
        return ["".join(ch for ch, _ in row) for row in self.screen]

    def interrupt(self, cpu, number, _unused):
        r = self.reg
        ah, al = r("ah"), r("al")
        if number == 0x16 and ah == 0:
            if self.keys:
                r("ax", self.keys.popleft())
            else:
                # The interrupt hook has advanced past CD 16. Retry it on resume.
                r("ip", (r("ip") - 2) & 65535)
                self.waiting = True
                cpu.emu_stop()
        elif number == 0x21 and ah == 0x4C:
            self.code = al
            self.exited = True
            cpu.emu_stop()
        elif number != 0x10:
            raise ValueError(("unsupported interrupt", number, ah))
        elif ah == 0x0F:
            r("al", self.mode)
            r("ah", 80)
            r("bh", self.page)
        elif ah == 0:
            self.mode, self.page, self.pos = al, 0, 0
            self.screen = [[(" ", 7) for _ in range(80)] for _ in range(25)]
        elif ah == 1:
            self.shape = r("cx")
        elif ah == 2:
            assert r("bh") == self.page
            self.pos = r("dx")
        elif ah == 3:
            assert r("bh") == self.page
            r("cx", self.shape)
            r("dx", self.pos)
        elif ah == 5:
            self.page = al
        elif ah == 6 and al == 0:
            top, left, bottom, right = r("ch"), r("cl"), r("dh"), r("dl")
            assert 0 <= top <= bottom < 25 and 0 <= left <= right < 80
            for row in range(top, bottom + 1):
                self.screen[row][left : right + 1] = [(" ", r("bh"))] * (
                    right - left + 1
                )
        elif ah == 0x13 and al == 0:
            row, col = r("dh"), r("dl")
            count = r("cx")
            assert r("bh") == self.page == 0 and row < 25 and col + count <= 80
            data = bytes(cpu.mem_read(r("es") * 16 + r("bp"), count)).decode("cp437")
            self.screen[row][col : col + count] = [(c, r("bl")) for c in data]
            self.saw_processing |= data == "Processing, please wait..."
        elif ah == 9:
            row, col = divmod(self.pos, 256)
            count = r("cx")
            assert r("bh") == self.page == 0
            assert row < 25 and col + count <= 80
            glyph = bytes([al]).decode("cp437")
            self.screen[row][col : col + count] = [(glyph, r("bl"))] * count
            if row == 12 and glyph == ".":
                self.saw_processing |= "Processing, please wait..." in self.rows()[row]
        elif ah == 14 and al == 7:
            self.bells += 1
        else:
            raise ValueError(("unsupported video service", ah, al))

    def advance(self, keys=""):
        if self.exited:
            raise AssertionError("Attempt to resume a closed session")
        self.waiting = False
        self.keys.extend(ord(k) if isinstance(k, str) else k for k in keys)
        physical = self.reg("cs") * 16 + self.reg("ip")
        self.cpu.emu_start(physical, 0, count=2_000_000 + 100 * len(self.keys))
        assert self.waiting or self.exited, "Instruction budget exceeded"
        assert not self.keys, "Program exited with scripted inputs still pending"
