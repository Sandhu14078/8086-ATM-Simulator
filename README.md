# 8086 ATM Simulator

A keyboard-driven ATM written in 16-bit x86 assembly for EMU8086. It runs one simulated account in memory and draws the entire interface with BIOS text services.

I built this as a two-person assembly language project with Mohammad Hikman. I maintain this public edition under [@Sandhu14078](https://github.com/Sandhu14078).

![The five transaction choices on the 80-column ATM screen](docs/menu.png)

## Run it in EMU8086

1. Install EMU8086 on Windows. Clone this repository or download and extract the source ZIP.
2. Open [src/main.asm](src/main.asm). This is the complete program, with no external includes or data files.
3. Select **Run** in the 4.08 editor or **Emulate** in versions that use that label. Select **Run** in the emulator.
4. Focus the emulated screen, press a key and enter the demo PIN `1234`. Press **Enter** to submit it.

Menu keys act immediately. Use **Enter** after a PIN or amount, **Backspace** to edit, and any key to dismiss a result. Type amounts as whole rupees without commas.

## Try a transaction

Start with PKR 10,000 and follow these steps in one session.

| Key | Action | Result |
| --- | --- | --- |
| `1` | Check the balance | PKR 10,000 |
| `2` | Deposit `1200` | PKR 11,200 |
| `3` | Withdraw `1500` | PKR 9,700 |
| `3` | Try to withdraw `250` | Rejected. The balance stays at PKR 9,700. |
| `4` | Enter the current PIN, then `0087` twice | The new PIN keeps both leading zeroes. |
| `5` | Press `N` to resume or `Y` to exit | After goodbye, press a key to return to DOS. |

The account can cover the last withdrawal, but the simulator dispenses cash in units of PKR 100. Dividing 250 by 100 leaves a remainder of 50, so the program skips the debit.

![The cash unit error with the previous balance of PKR 9,700 still visible](docs/denomination.png)

Both images show the 80 × 25 text cells captured from the assembled program during a Unicorn run and rendered with the BIOS colour attributes.

## How it works

- **Input.** BIOS interrupt `16h` reads one key at a time. The field editor tracks rejected keys separately so an entry like `12x` cannot silently become a deposit of 12.
- **PIN handling.** Each accepted digit appears as a star. `REPE CMPSB` compares four ASCII bytes. Three failed logins end the session. A PIN change requires the current PIN and two matching entries of a different PIN.
- **Arithmetic.** The parser multiplies the running value by ten and adds the next digit. It checks both the upper word of the product and the carry from addition. Withdrawals check the remainder and available funds before subtraction.
- **Display.** Repeated division by ten produces digits in reverse order. The stack reverses them for printing. BIOS interrupt `10h` writes a full label in one call.

The balance fits in one unsigned word. At PKR 65,535, a deposit of one rupee would wrap the register to zero. These three instructions in `do_deposit` keep that zero out of the account.

```asm
add ax, balance
jc dep_full
mov balance, ax
```

The demo PIN is stored in plain memory. Restarting restores the original PIN, balance and attempt counter. Use fictional data only.

## Verify the program

The optional [test runner](tools/verify.py) executes a DOS MZ build with [Unicorn](https://www.unicorn-engine.org/). It compares memory and screen output with an independent Python account model. The 67 checkpoints cover input editing, lockout, arithmetic limits, PIN changes and exit cleanup.

On Windows, with [JWasm](https://github.com/JWasm/JWasm) on your PATH and Python 3.9 or later, run these commands from the repository root.

```sh
python -m pip install unicorn==2.1.4
jwasm -mz src/main.asm
python tools/verify.py --exe main.EXE
```

The [test harness](tools/dos_fixture.py) supplies keyboard, video and DOS services. It can check a bell request but cannot measure audible sound or redraw timing in EMU8086.

## Future improvements

- Keep a short history of successful transactions and show it from the menu.
- Track the number of notes available in each denomination and reject requests the dispenser cannot fulfil.
