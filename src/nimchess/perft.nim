import position, strchess, move, movegen
export position

func generateMovesViaPseudoLegalText(
    position: Position, moves: var openArray[Move]
): int =
  ## Tests all moves that fit to the pieces on the source and target squares.
  result = 0

  template addIfPseudoLegal(move: Move) =
    let m = move
    if position.isPseudoLegal(m):
      moves[result] = m
      result += 1

  for source in position.occupancy:
    let moved = position.pieceAt(source)
    for target in a1 .. h8:
      let captured = position.pieceAt(target)
      addIfPseudoLegal newMove(source, target, moved, captured)
      if moved == king:
        addIfPseudoLegal newMove(source, target, moved, castled = true)
      if moved == pawn:
        addIfPseudoLegal newMove(source, target, moved, pawn, enPassant = true)
        for promoted in knight .. queen:
          addIfPseudoLegal newMove(source, target, moved, captured, promoted = promoted)

func perft*(
    position: Position,
    depth: int,
    printRootMoveNodes: static bool = false,
    usePseudoLegalTest: static bool = false,
): int64 =
  if depth <= 0:
    return 1
  var moves {.noinit.}: array[320, Move]
  let numMoves =
    when usePseudoLegalTest:
      position.generateMovesViaPseudoLegalText(moves)
    else:
      position.generateMoves(moves)
  assert numMoves < 320
  for move in moves.toOpenArray(0, numMoves - 1):
    if not position.leavesKingInCheck(move):
      let nodes =
        if depth == 1:
          1
        else:
          position.doMove(move).perft(
            depth - 1, usePseudoLegalTest = usePseudoLegalTest
          )
      when printRootMoveNodes:
        debugEcho "    ", move, " ", nodes, " ", position.doMove(move).fen
      result += nodes
