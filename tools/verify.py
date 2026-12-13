"""Compare complete 16-bit ATM sessions with an independent Python reference model."""

import argparse
from pathlib import Path
from dataclasses import dataclass

from dos_fixture import Machine

ENTER, BACK = "\r", "\b"
LOGIN = " 1234\r"
MENU = "Choose a transaction"
AMOUNT = "Enter a whole amount from 1 to 65535."
DENOM = "Use a multiple of the displayed cash unit."
OVER = "Deposit exceeds the account limit of 65535."
LOW = "Insufficient balance."
CHANGED = "PIN changed successfully."


def edited(keys, capacity):
    """Logical field after editing. A rejected suffix must be erased in full."""
    prefix = ""
    rejected = 0
    for k in keys:
        if k == BACK:
            if rejected:
                if rejected < 65535:
                    rejected -= 1
            else:
                prefix = prefix[:-1]
        elif rejected or not ("0" <= k <= "9") or len(prefix) == capacity:
            rejected = min(65535, rejected + 1)
        else:
            prefix += k
    return None if rejected or not prefix else prefix


@dataclass
class Reference:
    balance: int = 10000
    pin: str = "1234"
    tries: int = 3

    def login(self, field):
        if edited(field, 4) == self.pin:
            return MENU
        self.tries -= 1
        return "Card blocked" if not self.tries else "PIN rejected"

    def money(self, op, field):
        digits = edited(field, 5)
        amount = int(digits) if digits else 0
        if not 1 <= amount <= 65535:
            return AMOUNT
        if op == "2":
            if self.balance + amount > 65535:
                return OVER
            self.balance += amount
            return "Deposit successful."
        if amount % 100:
            return DENOM
        if self.balance < amount:
            return LOW
        self.balance -= amount
        return "Withdrawal successful."

    def change(self, fields):
        old = edited(fields[0], 4)
        if old != self.pin:
            return "Current PIN rejected."
        new = edited(fields[1], 4)
        if new is None or len(new) != 4:
            return "The new PIN must contain exactly four digits."
        if new == old:
            return "Choose a PIN different from the current PIN."
        if edited(fields[2], 4) != new:
            return "Confirmation does not match the new PIN."
        self.pin = new
        return CHANGED


def describe(field):
    if len(field) > 60:
        return f"{len(field):,} keystrokes"
    return (
        field.replace(BACK, "⌫").replace(ENTER, "↵").replace("\x00", "[extended key]")
        or "[empty]"
    )


class Suite:
    def __init__(self, image):
        self.image = image
        self.results = []

    def start(self, keys=LOGIN, video=(3, 0, 0x0607, 0x0804)):
        machine = Machine(self.image, video)
        machine.advance(keys)
        return machine

    def check(
        self, name, action, machine, model, message, color=None, amount_line=False
    ):
        rows = machine.rows()
        row = next((i for i, s in enumerate(rows) if message in s), None)
        assert row is not None, (name, message, rows)
        pos = rows[row].index(message)
        rendered = "".join(
            ch for ch, _ in machine.screen[row][pos : pos + len(message)]
        )
        if color is not None:
            assert all(
                attr == color
                for _, attr in machine.screen[row][pos : pos + len(message)]
            ), name
            if color == 0x1C:
                assert machine.bells > 0, name
        assert (machine.balance, machine.pin, machine.tries_left) == (
            model.balance,
            model.pin,
            model.tries,
        ), name
        assert rows[1][3] == "╔" and rows[23][76] == "╝", name
        assert all(rows[r][3] == "║" and rows[r][76] == "║" for r in range(2, 23)), name
        if amount_line:
            assert f"Balance   PKR {model.balance:,}" in "\n".join(rows), name
        assert "8086   /   ATM SIMULATOR" in rows[2], name
        if message == MENU:
            assert "Demo checking account" in rows[7] and "**** **** 0001" in rows[8], (
                name
            )
            assert all(
                word in "\n".join(rows) for word in ("[1]", "[2]", "[3]", "[4]", "[5]")
            ), name
        expected = f"{message} / {model.balance:,}"
        actual = f"{rendered} / {machine.balance:,}"
        self.results.append((name, action, expected, actual))

    def run(self):
        ref = Reference()
        m = self.start("")
        assert "Changes last until you close this session." in m.rows()[14]
        self.check("Welcome", "Cold start", m, ref, "Welcome")
        m.advance(" ")
        self.check("PIN prompt", "Any key", m, ref, "Please enter your PIN")
        m.advance("12")
        assert "12" not in m.rows()[12] and "**" in m.rows()[12]
        self.check("Masked echo", "Type 12", m, ref, "**")
        m.advance("34\r")
        self.check("Correct PIN", "1234 ↵", m, ref, ref.login("1234"))
        assert m.saw_processing
        ref = Reference()
        m = self.start(" ")
        for i in range(1, 4):
            msg = ref.login("0000")
            m.advance("0000\r")
            assert f"Attempts remaining {3 - i}" in "\n".join(m.rows())
            self.check(
                f"Wrong PIN #{i}", f"0000 ↵ ; {3 - i} attempts left", m, ref, msg, 0x1C
            )
            if i < 3:
                m.advance(" ")
        m.advance(" ")
        self.closed("Lockout exit", "Acknowledge Card blocked", m, (3, 0, 0x0607, 0))
        for name, field in [
            ("Short PIN", "123"),
            ("Long PIN", "12345"),
            ("Embedded letter", "12a4"),
            ("Invalid suffix after PIN", "1234a"),
            ("Empty PIN", ""),
            ("Extended key", "1234\x00"),
            ("Edit PIN", "129\b34"),
            ("Correct extra digit", "12345\b"),
            ("Erase invalid suffix", "12a3\b\b34"),
            ("Backspace at start", "\b1234"),
        ]:
            ref = Reference()
            m = self.start(" " + field + ENTER)
            msg = ref.login(field)
            self.check(
                name, describe(field) + " ↵", m, ref, msg, 0x1C if msg != MENU else None
            )
        ref = Reference()
        m = self.start(" 9999\r 1234\r")
        ref.login("9999")
        self.check(
            "Login after retry",
            "9999 ↵, acknowledge, 1234 ↵",
            m,
            ref,
            ref.login("1234"),
        )
        m = self.start(LOGIN + "1")
        self.check(
            "Balance inquiry", "1", m, Reference(), "Balance inquiry", amount_line=True
        )
        for name, op, field in [
            ("Deposit", "2", "1200"),
            ("Zero deposit", "2", "0"),
            ("Empty deposit", "2", ""),
            ("Deposit limit exactly", "2", "55535"),
            ("Deposit sum overflow", "2", "55536"),
            ("Input final-add overflow", "2", "65536"),
            ("Input product overflow", "2", "99999"),
            ("Deposit with letter", "2", "12x"),
            ("Signed value", "2", "-100"),
            ("Decimal point", "2", "2.50"),
            ("Too many digits", "2", "100000"),
            ("Very long field", "2", "9" * 70000),
            ("Saturated suffix stays invalid", "2", "9" * 65540 + BACK),
            ("Leading zeroes", "2", "00001"),
            ("Backspace amount", "2", "129\b0"),
            ("Edit excess digit", "2", "000015\b"),
            ("Withdraw", "3", "1500"),
            ("Zero withdrawal", "3", "0"),
            ("Insufficient funds", "3", "10100"),
            ("Exact full balance", "3", "10000"),
            ("Wrong denomination", "3", "250"),
            ("Non-digit withdrawal", "3", "1a0"),
            ("Empty withdrawal", "3", ""),
            ("Withdrawal word limit", "3", "99999"),
        ]:
            ref = Reference()
            m = self.start(LOGIN + op + field + ENTER)
            msg = ref.money(op, field)
            self.check(
                name,
                op + " then " + describe(field) + " ↵",
                m,
                ref,
                msg,
                0x1A if "successful" in msg else 0x1C,
                True,
            )
        for name, first, second in [
            ("Debit from zero", ("3", "10000"), ("3", "100")),
            ("Credit from zero", ("3", "10000"), ("2", "65535")),
            ("Credit at maximum", ("2", "55535"), ("2", "1")),
            ("Cumulative transactions", ("2", "1200"), ("3", "1500")),
        ]:
            ref = Reference()
            m = self.start(
                LOGIN
                + first[0]
                + first[1]
                + ENTER
                + " "
                + second[0]
                + second[1]
                + ENTER
            )
            ref.money(*first)
            msg = ref.money(*second)
            self.check(
                name,
                f"{first[0]}({first[1]}) then {second[0]}({second[1]})",
                m,
                ref,
                msg,
                0x1A if "successful" in msg else 0x1C,
                True,
            )
        for name, fields in [
            ("Change PIN", ["1234", "0087", "0087"]),
            ("Wrong old PIN", ["9999"]),
            ("Malformed old PIN", ["123"]),
            ("Non-digit new PIN", ["1234", "12a4"]),
            ("Short new PIN", ["1234", "567"]),
            ("Long new PIN", ["1234", "56789"]),
            ("Same as old PIN", ["1234", "1234"]),
            ("Mismatch", ["1234", "5678", "5679"]),
            ("Invalid confirmation", ["1234", "5678", "56789"]),
        ]:
            ref = Reference()
            m = self.start(LOGIN + "4" + "".join(f + ENTER for f in fields))
            msg = ref.change(fields)
            self.check(
                name,
                "4 then " + " / ".join(fields),
                m,
                ref,
                msg,
                0x1A if msg == CHANGED else 0x1C,
            )
        ref = Reference(pin="0087")
        m = self.start(LOGIN + "41234\r0087\r0087\r 41234\r")
        self.check(
            "Previous PIN retired",
            "Change to 0087 then attempt change with 1234",
            m,
            ref,
            "Current PIN rejected.",
            0x1C,
        )
        m.advance(" 40087\r4321\r4321\r")
        ref.pin = "4321"
        self.check("New PIN reusable", "Change again using 0087", m, ref, CHANGED, 0x1A)
        m = self.start(LOGIN + "?")
        self.check(
            "Invalid menu key",
            "?",
            m,
            Reference(),
            "Choose a valid menu number (1-5).",
            0x1C,
        )
        m.advance(" 5?")
        self.check(
            "Invalid exit key",
            "5 then ?",
            m,
            Reference(),
            "Please select Y or N.",
            0x1C,
        )
        m.advance(" n")
        self.check("Decline exit", "Acknowledge then n", m, Reference(), MENU)
        m.advance("5Y")
        self.check("Confirm exit", "5 then Y", m, Reference(), "Session closed")
        m.advance(" ")
        self.closed("Return to DOS", "Acknowledge goodbye", m, (3, 0, 0x0607, 0))
        for label, video in [
            ("Nonstandard entry mode", (1, 1, 0x0506, 0x1010)),
            ("Graphics entry fallback", (0x13, 0, 0, 0)),
        ]:
            m = self.start(LOGIN + "5y ", video)
            self.closed(
                label, "Full session from mode " + hex(video[0]), m, (3, 0, 0x0607, 0)
            )
        m = self.start(LOGIN + "2a\b1\r 1")
        assert not any(
            "Invalid suffix" in line or "Deposit successful" in line
            for line in m.rows()
        )
        self.check(
            "Fresh view after edit",
            "Deposit a⌫1 then reopen balance",
            m,
            Reference(balance=10001),
            "Balance inquiry",
            amount_line=True,
        )

    def closed(self, name, action, m, expected):
        actual = (m.mode, m.page, m.shape, m.pos)
        assert (
            m.exited
            and m.code == 0
            and m.reg("sp") == m.initial_sp
            and actual == expected
        ), name
        self.results.append(
            (
                name,
                action,
                "DOS 0, restored " + str(expected),
                "DOS " + str(m.code) + ", restored " + str(actual),
            )
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--exe",
        type=Path,
        required=True,
        help="DOS MZ executable built from src/main.asm",
    )
    args = parser.parse_args()
    if not __debug__:
        parser.error("Run without Python optimization so assertions are enabled.")
    if not args.exe.is_file():
        parser.error(f"No executable at {args.exe}. Assemble src/main.asm first.")
    suite = Suite(args.exe.read_bytes())
    suite.run()
    for i, (name, _, expected, actual) in enumerate(suite.results, 1):
        print(f"{i:02d} PASS {name} | expected {expected} | actual {actual}")
    print(f"{len(suite.results)} passed, 0 failed")


if __name__ == "__main__":
    main()
