## UCI protocol server implementation for chess engine authors.
##
## This module provides everything needed to make a chess engine speak UCI.
## The engine author inherits from ``EngineBase`` and overrides the methods
## they need (only ``onGo`` is required). The library handles all UCI
## protocol parsing, position management, and threading.
##
## The ``onGo`` method runs in a separate thread and must:
## - Check ``stopFlag`` periodically and stop when it becomes true
## - Call ``sendUciInfo`` to report search progress
## - Return the best move found (the server sends ``bestmove`` automatically)
##
## Example:
##
## .. code-block:: nim
##   import nimchess/uciserver
##
##   type MyEngine = ref object of EngineBase
##
##   method onGo(engine: MyEngine, params: GoParams): Move =
##     let position = params.game.currentPosition
##     # ... perform search, checking params.stopFlag[] periodically ...
##
##     return bestMove
##
##   var server = newUciServer(
##     name = "MyEngine 1.0",
##     author = "Me",
##     engine = MyEngine(),
##   )
##   server.uciLoop()

import std/[strutils, atomics, options, times, strformat]
import position, types, ucitypes, game, strchess, movegen, perft

export ucitypes, game

type
  GoParams* = object ## Parameters passed to the search handler
    game*: Game ## Game state including position history, for repetition detection etc.
    searchMoves*: seq[Move] ## Moves to search (all legal moves if no restriction given)
    limit*: Limit ## Time, depth, and node limits
    ponder*: bool ## Pondering mode
    stopFlag*: ptr Atomic[bool] ## Check periodically; stop searching when true

  EngineBase* = ref object of RootObj
    ## Base type for UCI engines. Inherit from this and override the
    ## methods you need. Only ``onGo`` must be implemented; all other
    ## methods default to no-ops.

  CommandHandler* = proc(game: var Game, params: seq[string])
    ## Handler for a custom command. Receives the current game state
    ## (mutable, so it can modify the position) and the command parameters.

  CustomCommand* = object ## A custom command registered with the server
    name*: string
    helpText*: string
    handler*: CommandHandler

  SearchThreadInput = object
    engine: EngineBase
    params: GoParams
    searchRunningFlag: ptr Atomic[bool]

  UciServer* = object ## UCI server that manages the protocol loop
    name*: string
    author*: string
    options*: seq[EngineOption]
    game*: Game ## Current game state (public for custom command access)
    engine: EngineBase
    customCommands*: seq[CustomCommand]
    stopFlag: Atomic[bool]
    searchRunning: Atomic[bool]
    searchThread: ref Thread[SearchThreadInput]

func `=copy`*(dest: var UciServer, source: UciServer) {.error.}

# --- EngineBase methods ---
# Override these in your EngineBase subtype.

method onGo*(engine: EngineBase, params: GoParams): Move {.base, gcsafe.} =
  ## Runs in a separate thread when the GUI sends ``go``.
  ## Must be overridden. Return the best move found; the server sends
  ## ``bestmove`` automatically.
  doAssert false, "onGo must be implemented by the engine"

method onSetOption*(engine: EngineBase, name, value: string) {.base, gcsafe.} =
  ## Called when the GUI sends ``setoption name <name> value <value>``.
  ## For button-type options, value will be empty.
  discard

method onNewGame*(engine: EngineBase) {.base, gcsafe.} =
  ## Called when the GUI sends ``ucinewgame``.
  discard

method onQuit*(engine: EngineBase) {.base, gcsafe.} =
  ## Called when the GUI sends ``quit`` or EOF is reached.
  discard

# --- UCI output helpers ---
# These are safe to call from the search thread.

proc sendBestMove*(move: Move, position: Position, ponder = none(Move)) =
  ## Outputs a ``bestmove`` line. Call this from your search handler when done.
  var line = "bestmove " & move.toUCI(position)
  if ponder.isSome:
    let ponderPos = position.doMove(move)
    line &= " ponder " & ponder.get.toUCI(ponderPos)
  echo line

proc sendUciInfo*(info: UciInfo, position: Position) =
  ## Outputs an ``info`` line. Call this from your search handler to report progress.
  var line = "info"
  if info.depth.isSome:
    line &= " depth " & $info.depth.get
  if info.seldepth.isSome:
    line &= " seldepth " & $info.seldepth.get
  if info.multipv.isSome:
    line &= " multipv " & $info.multipv.get
  if info.score.isSome:
    line &= " score " & $info.score.get
  if info.nodes.isSome:
    line &= " nodes " & $info.nodes.get
  if info.nps.isSome:
    line &= " nps " & $info.nps.get
  if info.hashfull.isSome:
    line &= " hashfull " & $info.hashfull.get
  if info.tbhits.isSome:
    line &= " tbhits " & $info.tbhits.get
  if info.timeSeconds.isSome:
    line &= " time " & $(int(info.timeSeconds.get * 1000))
  if info.pv.isSome and info.pv.get.len > 0:
    line &= " pv " & info.pv.get.notation(position).strip()
  if info.string.isSome:
    line &= " string " & info.string.get
  echo line

proc sendInfoString*(s: string) =
  ## Outputs an ``info string`` line.
  echo "info string ", s

# --- Internal implementation ---

proc runSearchThread(input: SearchThreadInput) {.thread, nimcall.} =
  input.searchRunningFlag[].store(true)
  let bestMove = input.engine.onGo(input.params)
  sendBestMove(bestMove, input.params.game.currentPosition)
  input.searchRunningFlag[].store(false)

proc stopSearch(server: var UciServer) =
  server.stopFlag.store(true)
  if server.searchThread != nil:
    joinThread server.searchThread[]
  server.searchThread = nil

proc finalize(server: var UciServer) =
  server.stopSearch()
  server.engine.onQuit()

proc uciCommand(server: UciServer) =
  echo "id name ", server.name
  echo "id author ", server.author
  for opt in server.options:
    echo "option ", opt.formatOption()
  echo "uciok"

proc playMoves(server: var UciServer, params: seq[string]) =
  for param in params:
    server.game.addMove param

proc uciPosStringToGame*(uciPosString: string): Game =
  ## Converts the arguments of a UCI ``position`` command to a game, for example
  ## ``startpos moves e2e4 e7e5`` or ``fen <fenstring> moves <m1> ... <mN>``.
  ## The word ``fen`` and the moves are optional.
  ## Raises ``ValueError`` if the FEN is malformed or a move is illegal.

  # Normalize to "<fenstring> [moves ...]", so "startpos" and "fen" are handled the same
  var words: seq[string]
  for word in uciPosString.splitWhitespace:
    case word
    of "startpos":
      words.add classicalStartPos.fen.splitWhitespace
    of "fen":
      discard
    else:
      words.add word

  let
    movesIndex = words.find("moves")
    fenEnd = if movesIndex >= 0: movesIndex else: words.len

  result = newGame(startPosition = words[0 ..< min(fenEnd, 6)].join(" ").toPosition)
  for i in fenEnd + 1 ..< words.len:
    result.addMove words[i]

proc setPosition(server: var UciServer, params: seq[string]) =
  server.game = params.join(" ").uciPosStringToGame

proc go(server: var UciServer, params: seq[string]) =
  var goParams =
    GoParams(game: server.game, limit: default(Limit), stopFlag: addr server.stopFlag)

  var hasSearchMoves = false

  for i in 0 ..< params.len:
    if params[i] == "ponder":
      goParams.ponder = true
      continue

    try:
      goParams.searchMoves.add params[i].toMove(server.game.currentPosition)
      hasSearchMoves = true
      continue
    except CatchableError:
      discard

    if i + 1 < params.len:
      try:
        case params[i]
        of "depth":
          goParams.limit.depth = params[i + 1].parseInt
        of "nodes":
          goParams.limit.nodes = params[i + 1].parseInt
        of "movetime":
          goParams.limit.movetimeSeconds = some(params[i + 1].parseFloat / 1000.0)
        of "wtime":
          goParams.limit.timeSeconds[white] = params[i + 1].parseFloat / 1000.0
        of "btime":
          goParams.limit.timeSeconds[black] = params[i + 1].parseFloat / 1000.0
        of "winc":
          goParams.limit.incSeconds[white] = params[i + 1].parseFloat / 1000.0
        of "binc":
          goParams.limit.incSeconds[black] = params[i + 1].parseFloat / 1000.0
        of "movestogo":
          goParams.limit.movesToGo = params[i + 1].parseInt
        else:
          discard
      except ValueError:
        raise newException(ValueError, fmt"ValueError for {params[i]}")

  if not hasSearchMoves:
    goParams.searchMoves = server.game.currentPosition.legalMoves

  server.stopSearch()

  doAssert server.searchThread == nil
  server.stopFlag.store(false)
  server.searchThread = new Thread[SearchThreadInput]
  createThread(
    server.searchThread[],
    runSearchThread,
    SearchThreadInput(
      engine: server.engine,
      params: goParams,
      searchRunningFlag: addr server.searchRunning,
    ),
  )

proc runPerft(server: UciServer, params: seq[string]) =
  if params.len >= 1:
    let
      start = epochTime()
      nodes =
        server.game.currentPosition.perft(params[0].parseInt, printRootMoveNodes = true)
      s = epochTime() - start
    sendInfoString fmt"{nodes} nodes in {s.float:0.3f} seconds"
    sendInfoString fmt"{(nodes.float / s.float).int} nodes per second"
  else:
    sendInfoString "Missing depth parameter"

# --- Help system ---

const builtinHelp = [
  ("uci", "Identify engine and list options, then send uciok."),
  ("isready", "Ping the engine; responds with readyok."),
  ("setoption", "setoption name <id> [value <x>] -- Set an engine option."),
  (
    "position",
    "position [fen <fenstring> | startpos] [moves <m1> ... <mN>] -- Set up a position.",
  ),
  (
    "go",
    "go [depth|nodes|movetime|wtime|btime|winc|binc|movestogo|ponder|infinite|searchmoves <x>]... -- Start searching.",
  ),
  ("stop", "Stop the current search."),
  ("quit", "Quit the engine."),
  ("ucinewgame", "Signal that the next search is from a different game."),
  ("ponderhit", "The expected ponder move was played."),
  ("print", "print [debug] -- Print the current board position."),
  ("fen", "Print the FEN of the current position."),
  (
    "moves",
    "moves <m1> ... <mN> -- Play moves on the current position. Accepts UCI and SAN notation.",
  ),
  (
    "perft",
    "perft [depth] -- Run perft on the current position and print node counts per move.",
  ),
  ("help", "help [command] -- Show available commands or help for a specific command."),
]

proc printHelp(server: UciServer, params: seq[string]) =
  if params.len == 0:
    echo "Available commands:"
    for (name, _) in builtinHelp:
      echo "  ", name
    for cmd in server.customCommands:
      echo "  ", cmd.name
    echo "Use 'help <command>' for details."
  else:
    let target = params[0]
    for (name, text) in builtinHelp:
      if name == target:
        echo text
        return
    for cmd in server.customCommands:
      if cmd.name == target:
        echo cmd.helpText
        return
    echo "Unknown command: ", target

# --- Constructor ---

proc newUciServer*(
    name: string,
    author: string,
    engine: EngineBase,
    options: openArray[EngineOption] = [],
    customCommands: openArray[CustomCommand] = [],
): UciServer =
  ## Creates a new UCI server that dispatches protocol events to ``engine``.
  doAssert engine != nil, "engine must not be nil"
  result = UciServer(
    name: name,
    author: author,
    options: @options,
    engine: engine,
    customCommands: @customCommands,
    game: newGame(),
  )

# --- Main loop ---

proc dispatchCommand(server: var UciServer, command: string): bool =
  ## Dispatches a single command. Returns false if the server should quit.
  result = true

  let params = command.splitWhitespace()

  if params.len == 0 or params[0] == "":
    return

  case params[0]
  of "uci":
    server.uciCommand()
  of "isready":
    echo "readyok"
  of "setoption":
    if params.len >= 3 and params[1] == "name":
      var nameEnd = params.len
      var valueStart = -1
      for i in 2 ..< params.len:
        if params[i] == "value" and i + 1 < params.len:
          nameEnd = i
          valueStart = i + 1
          break
      let optName = params[2 ..< nameEnd].join(" ")
      let optValue =
        if valueStart >= 0:
          params[valueStart ..^ 1].join(" ")
        else:
          ""
      server.engine.onSetOption(optName, optValue)
  of "position":
    server.setPosition(params[1 ..^ 1])
  of "go":
    server.go(params[1 ..^ 1])
  of "stop":
    server.stopSearch()
  of "ucinewgame":
    if server.searchRunning.load:
      sendInfoString("Can't start new game while search is running")
    else:
      server.engine.onNewGame()
  of "ponderhit":
    discard
  of "print":
    if params.len >= 2 and params[1] == "debug":
      echo server.game.currentPosition.debugString
    else:
      echo server.game.currentPosition
  of "fen":
    echo server.game.currentPosition.fen
  of "moves":
    try:
      server.playMoves(params[1 ..^ 1])
    except CatchableError:
      sendInfoString("Error: " & getCurrentExceptionMsg())
  of "perft":
    server.runPerft(params[1 ..^ 1])
  of "help":
    server.printHelp(params[1 ..^ 1])
  of "quit":
    return false
  else:
    var handled = false
    for cmd in server.customCommands:
      if params[0] == cmd.name:
        cmd.handler(server.game, params[1 ..^ 1])
        handled = true
        break

    if not handled:
      try:
        server.playMoves(params)
      except CatchableError:
        try:
          server.setPosition(params)
        except CatchableError:
          sendInfoString("Unknown command: " & params[0])

proc runCommand*(server: var UciServer, command: string) =
  ## Processes a single UCI command string, then finalizes (stops search, calls onQuit).
  ## Equivalent to running the uciLoop with the given command followed by ``quit``.
  discard server.dispatchCommand(command)
  server.finalize()

proc uciLoop*(server: var UciServer) =
  ## Runs the main UCI protocol loop. Reads from stdin, dispatches commands,
  ## and runs the search handler in a separate thread. Blocks until ``quit``
  ## is received or EOF is reached.
  while true:
    try:
      let command = readLine(stdin)
      if not server.dispatchCommand(command):
        server.finalize()
        break
    except EOFError:
      server.finalize()
      break
    except CatchableError:
      sendInfoString("Error: " & getCurrentExceptionMsg())
