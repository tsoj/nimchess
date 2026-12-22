import types, bitboard, position, castling
export types, position

type
  MoveType = enum
    notSomeMove
    normalMove
    captureMove
    castledMove
    enPassantMove
    normalPromotionKnightMove
    capturePromotionKnightMove
    normalPromotionBishopMove
    capturePromotionBishopMove
    normalPromotionRookMove
    capturePromotionRookMove
    normalPromotionQueenMove
    capturePromotionQueenMove

  Move* = distinct uint16
  # source: [0..5], target: [6..11], MoveFlag: [12..15]

func `==`*(a, b: Move): bool {.borrow.}

func getMoveType(
    captured = false, enPassant = false, castled = false, promoted = noPiece
): MoveType =
  if enPassant:
    assert captured and not castled and promoted == noPiece
    return enPassantMove
  if castled:
    assert not captured and not enPassant and promoted == noPiece
    return castledMove
  if captured:
    case promoted
    of knight:
      capturePromotionKnightMove
    of bishop:
      capturePromotionBishopMove
    of rook:
      capturePromotionRookMove
    of queen:
      capturePromotionQueenMove
    else:
      assert promoted == noPiece
      captureMove
  else:
    case promoted
    of knight:
      normalPromotionKnightMove
    of bishop:
      normalPromotionBishopMove
    of rook:
      normalPromotionRookMove
    of queen:
      normalPromotionQueenMove
    else:
      assert promoted == noPiece
      normalMove

func newMove*(
    source, target: Square,
    captured = false,
    enPassant = false,
    castled = false,
    promoted = noPiece,
): Move =
  let moveType = getMoveType(captured, enPassant, castled, promoted)

  assert source != noSquare
  assert target != noSquare
  assert source.uint16 in 0u16 .. 0b111111u16
  assert target.uint16 in 0u16 .. 0b111111u16
  assert moveType != notSomeMove
  assert moveType.uint16 in 0u16 .. 0b1111u16

  Move(source.uint16 or (target.uint16 shl 6) or (moveType.uint16 shl 12))

const noMove*: Move = Move(notSomeMove.uint16 shl 12)

func moveType(move: Move): MoveType =
  let i = (move.uint16 shr 12) and 0b1111u16
  if i in (MoveType.low.uint16 .. MoveType.high.uint16):
    MoveType(i)
  else:
    notSomeMove

func isNoMove*(move: Move): bool =
  move.moveType == notSomeMove

static:
  assert Move.default.isNoMove

func source*(move: Move): Square =
  Square(move.uint16 and 0b111111u16)

func target*(move: Move): Square =
  Square((move.uint16 shr 6) and 0b111111u16)

func promoted*(move: Move): Piece =
  case move.moveType
  of normalPromotionKnightMove, capturePromotionKnightMove: knight
  of normalPromotionBishopMove, capturePromotionBishopMove: bishop
  of normalPromotionRookMove, capturePromotionRookMove: rook
  of normalPromotionQueenMove, capturePromotionQueenMove: queen
  else: noPiece

func isCapture*(move: Move): bool =
  move.moveType in [
    captureMove, capturePromotionKnightMove, capturePromotionBishopMove,
    capturePromotionRookMove, capturePromotionQueenMove, enPassantMove,
  ]

func isTactical*(move: Move): bool =
  move.isCapture or move.promoted != noPiece

func isCastling*(move: Move): bool =
  move.moveType == castledMove

func isEnPassantCapture*(move: Move): bool =
  move.moveType == enPassantMove

func `$`*(move: Move): string =
  if move.isNoMove:
    return "0000"
  assert move.moveType != notSomeMove
  result = $move.source & $move.target
  if move.promoted != noPiece:
    result &= move.promoted.notation

func moved*(move: Move, position: Position): Piece =
  position.pieceAt(move.source)

func captured*(move: Move, position: Position): Piece =
  if move.isCastling:
    noPiece
  elif move.isEnPassantCapture:
    pawn
  elif move.isCapture:
    position.pieceAt(move.target)
  else:
    noPiece

func castlingSide*(move: Move, position: Position): CastlingSide =
  if move.target == position.rookSource[position.us][queenside]:
    return queenside
  kingside

func enPassantTargetSquare*(move: Move, position: Position): Square =
  template flipOrNot(sq: Square): auto =
    if position.us == white: sq else: sq.mirrorVertically

  if position[pawn].isSet(move.source) and
      not empty(move.source.toBitboard and rank(a2.flipOrNot())) and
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
    moved = move.moved(position)
    captured = move.captured(position)
    promoted = move.promoted
    capturedEnPassant = move.isEnPassantCapture
    us = position.us
    enemy = position.enemy
    occupancy = position.occupancy
    enPassantTarget = move.enPassantTargetSquare(position)

  if move.isCapture != (captured != noPiece):
    return false

  if moved notin pawn .. king or source notin a1 .. h8 or target notin a1 .. h8:
    return false

  # check that moved is okay
  if not position[us, moved].isSet(source):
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
    if not target.toBitboard.isSet(position.enPassantTarget):
      return false
    if not empty(target.toBitboard and occupancy):
      return false
    if moved != pawn or captured != pawn:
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
      if move.moveType == captureMove:
        return false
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
    moved = move.moved(position)
    captured = move.captured(position)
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
