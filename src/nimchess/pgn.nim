import strchess, position, game, san
import std/[strutils, strbasics, parseutils, strformat, streams, tables]

export game, position, move
export tables, streams

type PgnReader = object
  ## Splits a stream into lines. The stream is read in large chunks and lines are only
  ## slices of `buffer`, so that no allocation or stream access is needed for each line.
  stream: Stream
  buffer: string
  bufferPosition: int ## position of `buffer[0]` in the stream
  lineStart, lineEnd: int ## current line is `buffer[lineStart ..< lineEnd]`
  nextLineStart: int
  lineNumber: int ## number of the current line, starting from 1

proc newPgnReader(stream: Stream): PgnReader =
  PgnReader(stream: stream, bufferPosition: stream.getPosition())

proc nextLine(reader: var PgnReader): bool =
  ## Advances to the next line. Returns false at the end of the stream.
  const chunkSize = 1 shl 16

  var
    searchStart = reader.nextLineStart
    nextLineStart = -1
  while nextLineStart == -1:
    let newlineIndex = reader.buffer.find('\n', start = searchStart)
    if newlineIndex != -1:
      reader.lineEnd = newlineIndex
      nextLineStart = newlineIndex + 1
    else:
      # Keep only the unfinished line and read the next chunk behind it
      reader.buffer = reader.buffer.substr(reader.nextLineStart)
      reader.bufferPosition += reader.nextLineStart
      reader.nextLineStart = 0

      searchStart = reader.buffer.len
      reader.buffer.setLen(searchStart + max(chunkSize, searchStart))
      let numRead =
        reader.stream.readDataStr(reader.buffer, searchStart ..< reader.buffer.len)
      reader.buffer.setLen(searchStart + numRead)

      if numRead == 0:
        if reader.buffer.len == 0:
          return false
        reader.lineEnd = reader.buffer.len
        nextLineStart = reader.buffer.len

  reader.lineStart = reader.nextLineStart
  reader.nextLineStart = nextLineStart
  reader.lineNumber += 1
  if reader.lineEnd > reader.lineStart and reader.buffer[reader.lineEnd - 1] == '\r':
    reader.lineEnd -= 1
  true

proc unreadLine(reader: var PgnReader) =
  ## Makes the next call to `nextLine` return the current line again.
  reader.nextLineStart = reader.lineStart
  reader.lineNumber -= 1

# Some PGN files contain zero bytes, for example as padding at the end
const pgnWhitespace = Whitespace + {'\0'}

func strippedSlice(s: string, slice: Slice[int]): Slice[int] =
  ## Shrinks `slice` such that `s[slice]` has no leading or trailing whitespace.
  result = slice
  while result.a <= result.b and s[result.a] in pgnWhitespace:
    result.a += 1
  while result.a <= result.b and s[result.b] in pgnWhitespace:
    result.b -= 1

proc readHeaders(reader: var PgnReader): Table[string, string] =
  result = initTable[string, string]()

  while reader.nextLine():
    let line = reader.buffer.strippedSlice(reader.lineStart ..< reader.lineEnd)
    if line.len == 0:
      continue

    if reader.buffer[line.a] != '[':
      reader.unreadLine()
      break

    let spacePos = reader.buffer.find(' ', start = line.a, last = line.b)
    if reader.buffer[line.b] != ']' or spacePos == -1:
      raise newException(ValueError, "Invalid header format: " & reader.buffer[line])

    var value = reader.buffer.strippedSlice(spacePos + 1 .. line.b - 1)

    # Remove quotes if present
    if value.len >= 2 and reader.buffer[value.a] == '"' and reader.buffer[value.b] == '"':
      value = value.a + 1 .. value.b - 1

    result[reader.buffer[line.a + 1 ..< spacePos]] = reader.buffer[value]

func appendComment(target: var string, comment: string) =
  if target.len > 0:
    target.add ' '
  target.add comment

proc readMoveText(reader: var PgnReader, game: var Game): string =
  ## Reads the moves, annotations and result into `game`, starting from
  ## `game.startPosition`. Returns the comment before the first move.
  const
    separators = pgnWhitespace + {'.', '!', '?', '+', '#'}
    tokenEnds = separators + {'{', '(', ';'}

  var
    position = game.startPosition
    newPosition: Position
    preMoveComment = ""
    comment = ""
    commentEnd = '}'
    commentDepth = 0 # can be larger than 1 to support parsing RAV
    hasResult = false
    error = ""

  template buffer(): string =
    reader.buffer

  template finalizeComment() =
    strbasics.strip(comment) # in-place
    if game.annotatedMoves.len > 0:
      game.annotatedMoves[^1].annotation.appendComment(comment)
    else:
      preMoveComment.appendComment(comment)
    comment.setLen(0)

  while not hasResult and reader.nextLine():
    let lineEnd = reader.lineEnd
    var i = reader.lineStart

    if commentDepth > 0:
      comment.add ' '
    else:
      i += buffer.skipWhile(pgnWhitespace, start = i)
      if i < lineEnd and buffer[i] == '[':
        # Headers of the next game
        reader.unreadLine()
        break

    while i < lineEnd:
      let
        c = buffer[i]
        start = i
      i += 1

      if commentDepth > 0:
        if c == commentEnd:
          commentDepth -= 1
        elif c == '(' and commentEnd == ')':
          commentDepth += 1

        if commentDepth > 0:
          i += buffer.skipUntil({'(', ')', '}', '\n'}, start = i)
          comment.add buffer.toOpenArray(start, min(i, lineEnd) - 1)
        else:
          finalizeComment()
      elif c in {'{', '('}:
        commentDepth = 1
        commentEnd = if c == '{': '}' else: ')'
      elif c == ';':
        if i < lineEnd:
          comment = buffer[i ..< lineEnd]
          finalizeComment()
        break
      elif c notin separators:
        i += buffer.skipUntil(tokenEnds, start = i)
        template token(): untyped =
          buffer.toOpenArray(start, i - 1)

        let isNumber = buffer.skipWhile(Digits, start = start) == i - start
        if isNumber or c == '$':
          discard # move number or numeric annotation glyph
        elif c in {'0', '1', '*'} and
            (token == "1-0" or token == "0-1" or token == "1/2-1/2" or token == "*"):
          if not hasResult:
            game.result = buffer[start ..< i]
          hasResult = true
        elif error.len == 0:
          try:
            var move = token.sanToMove(position, newPosition)
            if move.isNoMove:
              # Null move, UCI notation, or illegal
              move = buffer[start ..< i].toMove(position)
              newPosition = position.doMove(move, allowNullMove = true)
            game.annotatedMoves.add (move: move, annotation: "")
            position = newPosition
          except ValueError as e:
            # Raised later, the rest of this game still needs to be skipped
            error = e.msg

  if error.len > 0:
    raise newException(ValueError, error)

  preMoveComment

proc readGame(reader: var PgnReader): Game =
  result = Game(headers: reader.readHeaders())

  # The starting position is only stored in startPosition
  if "FEN" in result.headers:
    result.startPosition = toPosition(result.headers["FEN"])
    result.headers.del("FEN")
  result.headers.del("SetUp")

  let preMoveComment = reader.readMoveText(result)
  if preMoveComment.len > 0:
    var key = "PreMoveComment"
    if key in result.headers:
      var n = 1
      while key & $n in result.headers:
        n += 1
      key = key & $n
    result.headers[key] = preMoveComment

proc nextGame(reader: var PgnReader, game: var Game, suppressWarnings: bool): bool =
  ## Reads the next valid game into `game`. Returns false if there is none.
  var firstLineNumber = 0

  while reader.nextLine():
    if reader.buffer.strippedSlice(reader.lineStart ..< reader.lineEnd).len == 0:
      continue
    if firstLineNumber == 0:
      firstLineNumber = reader.lineNumber
    reader.unreadLine()

    try:
      game = reader.readGame()
      return true
    except ValueError as e:
      if not suppressWarnings:
        echo &"WARNING: Failed to read game between lines {firstLineNumber} and {reader.lineNumber}\n--> ",
          e.msg

  false

iterator readPgnFromStreamIter*(stream: Stream, suppressWarnings = false): Game =
  ## Iterates over the games in `stream`, without loading the whole stream into memory.
  ## Games that can't be parsed are skipped.
  ##
  ## The stream is read in chunks. While iterating, its position may therefore be ahead of
  ## the current game. After leaving the loop, it is directly behind the last read game.
  var
    reader = newPgnReader(stream)
    game: Game
  try:
    while reader.nextGame(game, suppressWarnings = suppressWarnings):
      yield game
  finally:
    stream.setPosition(reader.bufferPosition + reader.nextLineStart)

iterator readPgnFileIter*(filename: string, suppressWarnings = false): Game =
  let fileStream = newFileStream(filename, fmRead)
  if fileStream == nil:
    raise newException(IOError, fmt"Couldn't open file: {filename}")
  try:
    for game in readPgnFromStreamIter(fileStream, suppressWarnings = suppressWarnings):
      yield game
  finally:
    fileStream.close()

proc readAllGames(stream: Stream, suppressWarnings: bool): seq[Game] =
  var
    reader = newPgnReader(stream)
    game: Game
  while reader.nextGame(game, suppressWarnings = suppressWarnings):
    result.add move(game)

proc readPgnFromStream*(stream: StringStream, suppressWarnings = false): seq[Game] =
  readAllGames(stream, suppressWarnings = suppressWarnings)

proc readPgnFromString*(content: string, suppressWarnings = false): seq[Game] =
  let stream = newStringStream(content)
  defer:
    stream.close()
  readAllGames(stream, suppressWarnings = suppressWarnings)

proc readPgnFile*(filename: string, suppressWarnings = false): seq[Game] =
  let stream = newFileStream(filename, fmRead)
  if stream == nil:
    raise newException(IOError, fmt"Couldn't open file: {filename}")
  defer:
    stream.close()
  readAllGames(stream, suppressWarnings = suppressWarnings)

func toPgnString*(game: Game): string =
  ## Convert a game to PGN. The "FEN" and "SetUp" tags are generated from
  ## `game.startPosition` and must not be present in `game.headers`.
  result = ""

  var headers = game.headers
  for key in ["FEN", "SetUp"]:
    doAssert key notin headers,
      "Set startPosition instead of using the \"" & key & "\" header"

  if game.startPosition != classicalStartPos:
    headers["FEN"] = game.startPosition.fen
    headers["SetUp"] = "1"

  const canonicalOrder = ["Event", "Site", "Date", "Round", "White", "Black", "Result"]

  for key in canonicalOrder:
    if key in headers:
      result &= &"[{key} \"{headers[key]}\"]\n"

  # Add headers
  for key, value in headers:
    if key notin canonicalOrder:
      result &= &"[{key} \"{value}\"]\n"

  # Add empty line after headers
  if headers.len > 0:
    result &= "\n"

  # Add moves
  var position = game.startPosition

  if position.us == black:
    result &= fmt"{position.currentFullmoveNumber}... "

  for i, am in game.annotatedMoves:
    # Add move number for white moves
    if position.us == white:
      result &= fmt"{position.currentFullmoveNumber}. "

    # Add the move in SAN notation
    result &= am.move.toSAN(position)

    # Add annotation as comment if present
    if am.annotation.len > 0:
      if '}' in am.annotation:
        result &= " (" & am.annotation & ")"
      else:
        result &= " {" & am.annotation & "}"

    # Add space after move (except for last move)
    if i < game.annotatedMoves.len - 1:
      result &= " "

    # Add line break every few moves for readability
    if i mod 16 == 15: # Line break every 8 move pairs
      result &= "\n"

    position = position.doMove(am.move, allowNullMove = true)

  # Add result
  if game.result != "":
    if game.annotatedMoves.len > 0:
      result &= " "
    result &= game.result

  result &= "\n"

func toPgnString*(games: seq[Game]): string =
  for game in games:
    result &= game.toPgnString & "\n\n"
