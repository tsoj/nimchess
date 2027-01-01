import types, bitboard, position, castling
export types, position

type
  MoveType = enum
    notSomeMove
    normalMove
    castledMove
    enPassantMove

  Move* = distinct uint32
  # source: [0..6], target: [7..13], moved: [14..16], captured: [17..19],
  # promoted: [20..22], MoveType: [23..24]
  # All of this is stored xor `noMoveBits`, so that zero-initialized moves are `noMove`

func `==`*(a, b: Move): bool {.borrow.}

func toBits(
    source, target: Square, moved, captured, promoted: Piece, moveType: MoveType
): uint32 =
  source.uint32 or (target.uint32 shl 7) or (moved.uint32 shl 14) or
    (captured.uint32 shl 17) or (promoted.uint32 shl 20) or (moveType.uint32 shl 23)

const noMoveBits = toBits(noSquare, noSquare, noPiece, noPiece, noPiece, notSomeMove)

func bits(move: Move): uint32 =
  move.uint32 xor noMoveBits

func newMove*(
    source, target: Square,
    moved: Piece,
    captured = noPiece,
    enPassant = false,
    castled = false,
    promoted = noPiece,
): Move =
  ## Creates a move. For castling, `target` is the square of the rook. For en passant,
  ## `captured` must be `pawn`.
  assert source != noSquare
  assert target != noSquare
  assert moved != noPiece
  assert not enPassant or
    (moved == pawn and captured == pawn and not castled and promoted == noPiece)
  assert not castled or (moved == king and captured == noPiece and promoted == noPiece)
  assert promoted == noPiece or (moved == pawn and promoted in knight .. queen)

  let moveType =
    if enPassant:
      enPassantMove
    elif castled:
      castledMove
    else:
      normalMove

  Move(toBits(source, target, moved, captured, promoted, moveType) xor noMoveBits)

const noMove*: Move = Move(0)

func moveType(move: Move): MoveType =
  MoveType((move.bits shr 23) and 0b11)

func isNoMove*(move: Move): bool =
  move.moveType == notSomeMove

func source*(move: Move): Square =
  Square(move.bits and 0b1111111)

func target*(move: Move): Square =
  Square((move.bits shr 7) and 0b1111111)

func moved*(move: Move): Piece =
  Piece((move.bits shr 14) and 0b111)

func captured*(move: Move): Piece =
  Piece((move.bits shr 17) and 0b111)

func promoted*(move: Move): Piece =
  Piece((move.bits shr 20) and 0b111)

static:
  assert Move.default == noMove
  assert noMove.isNoMove
  assert noMove.source == noSquare
  assert noMove.target == noSquare
  assert noMove.moved == noPiece
  assert noMove.captured == noPiece
  assert noMove.promoted == noPiece

func isCapture*(move: Move): bool =
  move.captured != noPiece

func isTactical*(move: Move): bool =
  move.isCapture or move.promoted != noPiece

func isCastling*(move: Move): bool =
  move.moveType == castledMove

func isEnPassantCapture*(move: Move): bool =
  move.moveType == enPassantMove

func `$`*(move: Move): string =
  if move.isNoMove:
    return "0000"
  result = $move.source & $move.target
  if move.promoted != noPiece:
    result &= move.promoted.notation

func castlingSide*(move: Move, position: Position): CastlingSide =
  if move.target == position.rookSource[position.us][queenside]:
    return queenside
  kingside

func enPassantTargetSquare*(move: Move, position: Position): Square =
  template flipOrNot(sq: Square): auto =
    if position.us == white: sq else: sq.mirrorVertically

  if move.moved == pawn and not empty(move.source.toBitboard and rank(a2.flipOrNot())) and
      not empty(move.target.toBitboard and rank(a4.flipOrNot())):
    let targetSquare = toSquare(rank(a3.flipOrNot()) and file(move.source))
    if not empty(
      position[pawn, position.enemy] and attackMaskPawnCapture(
        targetSquare, position.us
      )
    ):
      return targetSquare
  noSquare

func isPseudoLegal*(position: Position, move: Move): bool =
  if move.isNoMove:
    return false

  let
    target = move.target
    source = move.source
    moved = move.moved
    captured = move.captured
    promoted = move.promoted
    capturedEnPassant = move.isEnPassantCapture
    us = position.us
    enemy = position.enemy
    occupancy = position.occupancy
    enPassantTarget = move.enPassantTargetSquare(position)

  # check that moved is okay
  if moved == noPiece or not position[us, moved].isSet(source):
    return false

  # check that target is okay, but handle castle case extra
  if position[us].isSet(target) and not move.isCastling:
    return false

  # check that captured is okay, but handle en passant case extra
  if captured != noPiece and not position[enemy, captured].isSet(target) and
      not capturedEnPassant:
    return false
  if captured == noPiece and position[enemy].isSet(target):
    return false

  # handle the captured en passant case
  if capturedEnPassant:
    if moved != pawn or captured != pawn:
      return false
    if not target.toBitboard.isSet(position.enPassantTarget):
      return false
    if not empty(target.toBitboard and occupancy):
      return false

  if (moved in [knight, bishop, rook, queen] or (moved == king and not move.isCastling)) and
      empty(target.toBitboard and moved.attackMask(source, occupancy)):
    return false

  if moved == pawn:
    if homeRank(enemy).isSet(target) and promoted == noPiece:
      return false
    if captured != noPiece and
        empty(target.toBitboard and attackMaskPawnCapture(source, us)):
      return false
    elif captured == noPiece:
      if target.toBitboard != attackMaskPawnQuiet(source, us):
        if not empty(occupancy and attackMaskPawnQuiet(source, us)):
          return false

        let potentialEnPassantTarget = (
          attackMaskPawnQuiet(target, enemy) and attackMaskPawnQuiet(source, us) and
          homeRank(us).up(us).up(us)
        ).toSquare

        if potentialEnPassantTarget == noSquare or (
          potentialEnPassantTarget != enPassantTarget and
          not empty(attackMaskPawnCapture(source.up(us), us) and position[pawn, enemy])
        ):
          return false
      elif enPassantTarget != noSquare:
        return false

  if promoted != noPiece:
    if moved != pawn:
      return false
    if promoted notin knight .. queen:
      return false
    if empty(target.toBitboard and (rank(a1) or rank(a8))):
      return false

  if move.isCastling:
    let castlingSide = move.castlingSide(position)

    let
      kingSource = position[us, king].toSquare
      rookSource = position.rookSource[us][castlingSide]

    if kingSource != source:
      return false

    if rookSource != target or
        not empty(
          blockSensitive(us, castlingSide, kingSource, rookSource) and occupancy
        ):
      return false

    for checkSquare in checkSensitive(us, castlingSide, kingSource):
      if position.isAttacked(us, checkSquare):
        return false

  assert source != noSquare and target != noSquare and moved != noPiece
  true

func doNullMove*(position: Position): Position =
  result = position

  result.enPassantTarget = noSquare
  result.halfmovesPlayed += 1
  result.halfmoveClock += 1
  result.us = result.enemy

func doMove*(
    position: Position, move: Move, allowNullMove: static bool = false
): Position =
  when allowNullMove:
    if move.isNoMove:
      return position.doNullMove()

  assert position.isPseudoLegal(move), $position & ", " & $move
  let
    target = move.target
    source = move.source
    moved = move.moved
    captured = move.captured
    promoted = move.promoted
    us = position.us
    enemy = position.enemy

  result = position
  result.us = enemy
  result.enPassantTarget = move.enPassantTargetSquare(position)
  result.halfmovesPlayed = position.halfmovesPlayed + 1
  result.halfmoveClock =
    if moved == pawn or captured != noPiece:
      0
    else:
      position.halfmoveClock + 1

  if moved == king:
    result.rookSource[us] = [noSquare, noSquare]
  for side in queenside .. kingside:
    if result.rookSource[us][side] == source:
      result.rookSource[us][side] = noSquare
    if result.rookSource[enemy][side] == target:
      result.rookSource[enemy][side] = noSquare

  if move.isCastling:
    let castlingSide = move.castlingSide(position)
    result.removePiece(us, king, source)
    result.removePiece(us, rook, target)
    result.addPiece(us, king, castlingKingTarget(us, castlingSide))
    result.addPiece(us, rook, castlingRookTarget(us, castlingSide))
    return

  if move.isEnPassantCapture:
    result.removePiece(enemy, pawn, target.up(enemy))
  elif captured != noPiece:
    result.removePiece(enemy, captured, target)

  if promoted != noPiece:
    result.removePiece(us, pawn, source)
    result.addPiece(us, promoted, target)
  else:
    result.movePiece(us, moved, source, target)

func leavesKingInCheck*(position: Position, move: Move): bool =
  ## Returns true if the own king would be in check after the pseudo-legal `move`.
  if move.isCastling:
    return position.doMove(move).inCheck(position.us)

  let
    enemy = position.enemy
    kings = position[king, position.us]
    source = move.source.toBitboard
    target = move.target.toBitboard
    captured =
      if move.isEnPassantCapture:
        target.up(enemy)
      else:
        target
    occupancy = (position.occupancy and not (source or captured)) or target
    kingMoved = not empty(kings and source)
    kingSquare = (if kingMoved: kings xor source xor target else: kings).toSquare

  if kingSquare == noSquare:
    return false
  not empty(position.attackers(enemy, kingSquare, occupancy) and not captured)

func isLegal*(position: Position, move: Move): bool =
  position.isPseudoLegal(move) and not position.leavesKingInCheck(move)
