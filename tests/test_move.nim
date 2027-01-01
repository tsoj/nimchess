import unittest
import nimchess
import testdata/examplefens

suite "Move Tests":
  test "Moves store everything about themselves":
    for (fen, _) in perftFens:
      let root = fen.toPosition(suppressWarnings = true)
      var positions = @[root]
      for move in root.legalMoves:
        positions.add root.doMove(move)

      for position in positions:
        for move in position.legalMoves:
          check move.moved == position.pieceAt(move.source)
          check move.isCapture == (move.captured != noPiece)
          if move.isEnPassantCapture:
            check move.moved == pawn
            check move.captured == pawn
            check move.target == position.enPassantTarget
          elif move.isCastling:
            check move.moved == king
            check move.captured == noPiece
            check move.target in position.rookSource[position.us]
          else:
            check move.captured == position.pieceAt(move.target)
          check newMove(
            source = move.source,
            target = move.target,
            moved = move.moved,
            captured = move.captured,
            enPassant = move.isEnPassantCapture,
            castled = move.isCastling,
            promoted = move.promoted,
          ) == move

  test "All moves can be encoded":
    template checkMove(
        src, trg: Square, mov, cap, prom: Piece, isEnPassant, isCastled: bool
    ) =
      let move = newMove(
        src,
        trg,
        mov,
        cap,
        enPassant = isEnPassant,
        castled = isCastled,
        promoted = prom,
      )
      check not move.isNoMove
      check (move.source, move.target) == (src, trg)
      check (move.moved, move.captured, move.promoted) == (mov, cap, prom)
      check (move.isEnPassantCapture, move.isCastling) == (isEnPassant, isCastled)

    for source in a1 .. h8:
      for target in a1 .. h8:
        for captured in pawn .. noPiece:
          for moved in pawn .. king:
            checkMove(source, target, moved, captured, noPiece, false, false)
          for promoted in knight .. queen:
            checkMove(source, target, pawn, captured, promoted, false, false)
        checkMove(source, target, pawn, pawn, noPiece, true, false)
        checkMove(source, target, king, noPiece, noPiece, false, true)

  test "Exactly the generated moves are pseudo-legal":
    # Also tries moves where moved or captured don't fit to the position
    for (fen, _) in perftFens:
      let position = fen.toPosition(suppressWarnings = true)
      var generated: array[320, Move]
      let numGenerated = position.generateMoves(generated)

      var numPseudoLegal = 0
      template count(move: Move) =
        let m = move
        if position.isPseudoLegal(m):
          numPseudoLegal += 1
          check m in generated[0 ..< numGenerated]

      for source in a1 .. h8:
        for target in a1 .. h8:
          for captured in pawn .. noPiece:
            for moved in pawn .. king:
              count newMove(source, target, moved, captured)
            for promoted in knight .. queen:
              count newMove(source, target, pawn, captured, promoted = promoted)
          count newMove(source, target, pawn, pawn, enPassant = true)
          count newMove(source, target, king, castled = true)
      check numPseudoLegal == numGenerated

  test "Different moves are encoded differently":
    let
      capture = newMove(e5, d6, pawn, pawn)
      enPassant = newMove(e5, d6, pawn, pawn, enPassant = true)
      kingMove = newMove(e1, f1, king)
      castling = newMove(e1, f1, king, castled = true)
    check capture != enPassant
    check not capture.isEnPassantCapture
    check enPassant.isEnPassantCapture
    check enPassant.captured == pawn
    check kingMove != castling
    check not kingMove.isCastling
    check castling.isCastling

  test "Capturing a king can be encoded":
    let position = "4k3/8/8/8/8/8/8/4RK2 w - - 0 1".toPosition
    var numKingCaptures = 0
    for move in position.legalMoves:
      if move.captured == king:
        numKingCaptures += 1
    check numKingCaptures == 1

  test "No move":
    check noMove.isNoMove
    var
      uninitialized: Move
      uninitializedArray: array[3, Move]
    check uninitialized == noMove
    check uninitializedArray[1] == noMove
    check default(Move) == noMove
    check noMove.source == noSquare
    check noMove.target == noSquare
    check noMove.moved == noPiece
    check noMove.captured == noPiece
    check noMove.promoted == noPiece
    check not noMove.isCapture
    check $noMove == "0000"

  test "Impossible SAN moves are rejected":
    let position = "r3k2r/8/8/3pP3/8/4P3/P7/R3K2R w KQkq d6 0 1".toPosition
    check "exd6".toMove(position).isEnPassantCapture
    for san in [
      "a7", "a4=Q", "a3=Q", "axb3", "exd5", "exf6", "exe6", "exd6=Q", "a2", "axb4",
      "axa3", "e6=N", "Kxa1", "xe4",
    ]:
      expect ValueError:
        discard san.toMove(position)
