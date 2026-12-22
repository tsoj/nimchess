import position, strchess, move, movegen
export position

func generateMovesViaPseudoLegalText(
    position: Position, moves: var openArray[Move]
): int =
  static:
    assert sizeof(uint16) == sizeof(Move)
  result = 0
  for i in uint16.low .. uint16.high:
    let move = cast[Move](i)
    if position.isPseudoLegal(move):
      moves[result] = move
      result += 1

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
