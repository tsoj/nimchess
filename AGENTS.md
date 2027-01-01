# Repository Guidelines

nimchess: A fast and efficient chess library for Nim, with move generation and support for common chess formats.

## Project Structure & Module Organization
```
├── src/
│   ├── nimchess/
│   │   ├── types.nim     # Fundamental chess types: Square, Color, Piece, ColoredPiece
│   │   ├── bitboard.nim  # Bitboard operations & attack tables
│   │   ├── castling.nim  # Castling validation & target squares (internal, not exported)
│   │   ├── position.nim  # Chess position state: piece placement, castling rights, en passant, side to move, move counters
│   │   ├── move.nim      # Move encoding, `doMove`, `isLegal`
│   │   ├── movegen.nim   # Move generation, `legalMoves`, `isMate`
│   │   ├── san.nim       # Fast SAN move resolution (internal, not exported)
│   │   ├── strchess.nim  # FEN, SAN, UCI parsing/formatting
│   │   ├── game.nim      # Game representation & history
│   │   ├── pgn.nim       # PGN file I/O
│   │   ├── ucitypes.nim  # Shared UCI types: Limit, Score, UciInfo, EngineOption
│   │   ├── uciclient.nim # UCI chess engine communication and analysis
│   │   ├── uciserver.nim # UCI protocol server for chess engine authors
│   │   └── perft.nim     # Move generation verification
│   └── nimchess.nim      # Main library export module
└── tests/                # Test files named test_<modulename>.nim
```

## Dependencies

No external Nim dependencies — only the Nim stdlib is used. Do not add third-party packages.

## Test and Development Commands
- Test for compilation errors of single files: `nim check src/nimchess/somefile.nim`.
- Run specific test with: `nim r -d:release tests/test_sometest.nim`
- To run all tests, only do this: `nimble test -d:release -d:maxNumPerftNodes=100000`.
- Tests import `nimchess` (not individual submodules) via the path switch in `tests/config.nims`.
- The `-d:release` flag matters: perft tests are performance-sensitive.
- Prefer to use `nim r ...` instead of `nim c --run ...` to avoid leaving binaries around.

## Coding Style & Naming Conventions
- Language: Nim (`requires "nim >= 2.2.4"`).
- Code is formatted with [nph](https://github.com/arnetheduck/nph). Do not manually reformat code that nph would handle. For cases where specific formatting is important, use `#!fmt: off` and `#!fmt: on` to disable/enable nph.
- Naming: types `CamelCase`, procs/vars `camelCase`, modules lowercased without underscore (e.g., `strchess.nim`), except for test modules (e.g., `test_fenparsing.nim`).

## Key Architecture & Types

- **Bitboard-centric**: Board representation uses `Bitboard` (`uint64`). `Position` stores pieces as `array[pawn..king, Bitboard]` and colors as `array[white..black, Bitboard]`.
- **`Move` is `distinct uint32`**: An opaque type — do not manipulate the bits directly. Use the provided functions to create moves (`newMove`) and query properties (`source`, `target`, `moved`, `captured`, `promoted`, `isCapture`, `isCastling`, `isNoMove`, etc.). None of these need a `Position`. An empty/zero move is given with the constant `noMove`. Zero-initialized moves are equal to `noMove`.
- **`doMove` returns a new `Position`**: It is a functional/pure operation, not mutating. Do not expect in-place mutation.
- **`Game.startPosition` is the only source for the starting position**: The PGN parser and `newGame` don't store `FEN`/`SetUp` in `Game.headers`. `toPgnString` generates these tags and asserts that they were not set manually.
- **`Square` is an enum** with `noSquare` sentinel. `ColoredPiece` is a case object discriminated on `piece` (with `noPiece` as the empty variant) — always match the discriminator correctly.

## Error Handling

- **`doAssert`** for internal invariants and library-misuse checks (always evaluated, even with `-d:danger`). Example: checking a square is occupied before querying its piece.
- **`assert`** for hot-path sanity checks. They are still evaluated with `-d:release`, and only compiled out with `-d:danger` (or `--assertions:off`). Example: bounds checks in move encoding, pseudolegality checks in `doMove`.
- **Exceptions** for user-facing / input-facing errors (malformed FEN, illegal PGN, invalid engine state). Use only built-in Nim stdlib exception types (`ValueError`, `IOError`, `IndexDefect`, etc.); no custom exception classes.

## Performance

Performance matters in the core move generation and bitboard paths (move.nim, movegen.nim, bitboard.nim, position.nim). In these areas, prefer efficient code and avoid unnecessary allocations.

- Benchmark with LTO (see the flags in `README.md`). Without it, small functions are not inlined across modules, which makes move generation several times slower.

For non-hot-path code (FEN/PGN parsing, engine communication, string formatting), prefer simplicity and readability over performance-centric engineering. If fast performance comes naturally from simple code, great — but do not prematurely optimize these areas.

## Updating this file (AGENTS.md)

When changing this project in ways that are relevant to what is written here (e.g., module organization, types), be sure to update this file (AGENTS.md) accordingly.
