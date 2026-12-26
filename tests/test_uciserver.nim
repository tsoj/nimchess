import unittest, osproc, os
import nimchess/[uciclient, uciserver, movegen, strchess, move, game]
import shared_engine_tests

const fastchessBinPath {.strdefine.} = "fastchess"

const randomEngineSrc =
  currentSourcePath().parentDir / ".." / "examples" / "randomengine.nim"
const randomEngineBin = currentSourcePath().parentDir / "randomengine_testbin"

# Build the random engine before running tests
let (buildOutput, buildExitCode) = execCmdEx(
  "nim c -d:release --threads:on --path:" & currentSourcePath().parentDir / ".." / "src" &
    " -o:" & randomEngineBin & " " & randomEngineSrc
)
doAssert buildExitCode == 0, "Failed to build random engine:\n" & buildOutput

# Shared tests that work with any UCI engine
runEngineTests(testEngine = randomEngineBin)

suite "UCI Server - position string parsing":
  const fen = "4k3/8/8/8/8/8/4P3/4K3 w - - 3 7"

  test "startpos":
    for s in ["startpos", "startpos moves", "fen " & classicalStartPos.fen]:
      let game = s.uciPosStringToGame
      check game.startPosition == classicalStartPos
      check game.moves.len == 0

  test "FEN with and without the word fen":
    for s in ["fen " & fen, fen]:
      let game = s.uciPosStringToGame
      check game.startPosition == fen.toPosition
      check game.moves.len == 0

  test "Moves are played from the start position":
    let game = ("fen " & fen & " moves e2e4 e8d8").uciPosStringToGame
    check game.startPosition == fen.toPosition
    check game.moves.len == 2
    check game.currentPosition == fen.toPosition.doMove("e2e4").doMove("e8d8")

  test "Position history is kept":
    let game =
      "startpos moves g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1 f6g8".uciPosStringToGame
    check game.hasRepetition

  test "Invalid position strings":
    for s in [
      "", "foo", "moves e2e4", "fen", "startpos moves e2e5", "startpos moves e2e4 e2e4",
      "startpos moves 0000", "startpos moves foo",
    ]:
      expect ValueError:
        discard s.uciPosStringToGame

suite "UCI Server - fastchess compliance":
  test "fastchess --compliance":
    let (output, exitCode) =
      execCmdEx(fastchessBinPath & " --compliance " & randomEngineBin)
    if exitCode != 0:
      echo output
    check exitCode == 0

# Cleanup
removeFile(randomEngineBin)
