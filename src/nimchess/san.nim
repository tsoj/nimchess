import types, bitboard, position, move, castling

import std/[strutils, parseutils, strformat]

func parseSquare(file: 'a' .. 'h', rank: '1' .. '8'): Square =
  newSquare(file = file.ord - 'a'.ord, rank = rank.ord - '1'.ord)

func sanToMove*(
    san: openArray[char], position: Position, newPosition: var Position
): Move =
  ## Returns the legal move described by `san` and sets `newPosition` to the position
  ## after it. Returns `noMove` if there is no such move, in which case `newPosition` is
  ## unspecified. Raises `ValueError` if the notation is ambiguous.
  result = noMove

  let us = position.us
  var
    moved = pawn
    promoted = noPiece
    target = noSquare
    isCapture = false
    isCastling = false
    sources = position[us]
    last = san.skipUntil(Whitespace + {'+', '#'}) - 1

  if san.skip("O-O") > 0:
    moved = king
    isCastling = true
    target = position.rookSource[us][if san.skip("O-O-O") > 0: queenside else: kingside]
    if target == noSquare:
      return noMove
  else:
    if last >= 2 and san[last - 1] == '=':
      promoted = san[last].toColoredPiece.piece
      last -= 2

    if last < 1 or san[last - 1] notin 'a' .. 'h' or san[last] notin '1' .. '8' or
        promoted in [pawn, king]:
      return noMove
    target = parseSquare(san[last - 1], san[last])

    if san[0].isUpperAscii:
      moved = san[0].toColoredPiece.piece

    # Capture sign and disambiguation
    for c in san.toOpenArray(0, last - 2):
      case c
      of 'x':
        isCapture = true
      of 'a' .. 'h':
        sources &= file(parseSquare(c, '1'))
      of '1' .. '8':
        sources &= rank(parseSquare('a', c))
      else:
        discard

    # Castling can also be written as the king moving onto its own rook (Chess960)
    isCastling =
      moved == king and not isCapture and promoted == noPiece and
      target in position.rookSource[us]

  let
    isPieceMove = moved != pawn and not isCastling
    isEnPassant =
      moved == pawn and isCapture and promoted == noPiece and
      target == position.enPassantTarget
    captured =
      if isEnPassant:
        pawn
      elif isCapture:
        position.pieceAt(target)
      else:
        noPiece

  if isCapture and captured == noPiece:
    return noMove

  sources &= position[moved]
  if isPieceMove:
    # This already makes the move pseudo-legal
    if promoted != noPiece or position[us].isSet(target) or
        position[position.enemy].isSet(target) != isCapture:
      return noMove
    sources &= moved.attackMask(target, position.occupancy)
  elif moved == pawn and not isCapture:
    sources &= file(target)

  for source in sources:
    let move = newMove(
      source = source,
      target = target,
      moved = moved,
      captured = captured,
      enPassant = isEnPassant,
      castled = isCastling,
      promoted = promoted,
    )
    if not isPieceMove and not position.isPseudoLegal(move):
      continue
    let positionAfterMove = position.doMove(move)
    if positionAfterMove.inCheck(us):
      continue
    if not result.isNoMove:
      raise newException(
        ValueError,
        fmt"Ambiguous SAN move notation: {san.join} (possible moves: {result}, {move})",
      )
    result = move
    newPosition = positionAfterMove
