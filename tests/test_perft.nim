import unittest
import nimchess/[position, strchess, perft, movegen]
import testdata/examplefens

import std/[terminal, times]

const maxNumPerftNodes {.intdefine.} = int.high

proc testPerft(usePseudoLegalTest: static bool, maxNodes: int) =
  for (fen, trueNumNodesList) in perftFens:
    let position = fen.toPosition(suppressWarnings = true)

    for depth in 1 .. trueNumNodesList.len:
      let trueNumNodes = trueNumNodesList[depth - 1]

      if trueNumNodes > maxNodes:
        break

      let perftResult = position.perft(depth, usePseudoLegalTest = usePseudoLegalTest)
      check perftResult == trueNumNodes

suite "Perft Tests":
  test "Perft correctness":
    testPerft(usePseudoLegalTest = false, maxNodes = maxNumPerftNodes)

  test "Pseudo legality check based perft correctness":
    testPerft(usePseudoLegalTest = true, maxNodes = max(1000, maxNumPerftNodes div 10))

  test "legalMoves only leaves out moves that leave the king in check":
    for (fen, _) in perftFens:
      let root = fen.toPosition(suppressWarnings = true)
      var positions = @[root]
      for move in root.legalMoves:
        positions.add root.doMove(move)

      for position in positions:
        var
          moves: array[320, Move]
          expected: seq[Move]
        let numMoves = position.generateMoves(moves)
        for move in moves[0 ..< numMoves]:
          if not position.doMove(move).inCheck(position.us):
            expected.add move
        check position.legalMoves == expected

  test "Perft zero depth":
    let position = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1".toPosition
    check position.perft(0) == 1

  test "Perft negative depth":
    let position = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1".toPosition
    check position.perft(-1) == 1

  test "Speed perft benchmark":
    var totalNodes = 0
    let start = cpuTime()

    for (fen, numNodeList) in perftFens:
      let position = fen.toPosition(suppressWarnings = true)
      var depth = 0
      while depth + 1 < numNodeList.len and numNodeList[depth] <= maxNumPerftNodes:
        depth += 1
      if depth > 0:
        totalNodes += position.perft(depth).int

    let time = cpuTime() - start
    let nps = totalNodes.float / max(0.00001, time)

    # This is more of a benchmark than a test - we just ensure it completes
    check totalNodes > 0
    check nps > 0

    styledEcho styleBright,
      "Speed perft test: ", resetStyle, $int(nps / 1000.0), styleItalic, " knps"
