"
I run an `MCPServer` over newline-delimited JSON-RPC 2.0 `stdio`.

Two modes:
1. `runOnLineReadBlock:writeLineBlock:server:` / `runOnInputStream:outputStream:server:` — deterministic stream framing for unit tests and custom stream pipes.
2. `startOnStandardIOForServer:quitOnEof:` — live OS file-descriptor mode for `pharo --headless Pharo.image eval 'MCPPharoServer startStdio'`:
   - Immediately duplicates `fd 1` (`mcpOutFd := dup(1)`) and redirects `fd 1` to `fd 2` (`dup2(2, 1)`), so `Transcript`, `Stdio stdout`, C `printf`, and Clap `eval` return-value printing all go harmlessly to `stderr` and can NEVER corrupt MCP JSON-RPC stdout frames.
   - Reads `fd 0` (`stdin`) via `MCPPosixBlockingReader` on a dedicated `TFWorker` thread (never freezing the VM scheduler).
   - Exits cleanly via `Smalltalk snapshot: false andQuit: true` on `stdin` EOF when `quitOnEof` is true.
"
Class {
	#name : 'MCPStdioServerTransport',
	#superclass : 'Object',
	#instVars : [
		'server',
		'writeMutex'
	],
	#category : 'MCP-Transport-Stdio',
	#package : 'MCP-Transport-Stdio'
}

{ #category : 'instance creation' }
MCPStdioServerTransport class >> on: anMCPServer [

	^ self new
		  server: anMCPServer;
		  yourself
]

{ #category : 'running' }
MCPStdioServerTransport class >> startOnStandardIOForServer: anMCPServer quitOnEof: quitBoolean [

	^ (self on: anMCPServer) startOnStandardIOQuitOnEof: quitBoolean
]

{ #category : 'initialization' }
MCPStdioServerTransport >> initialize [

	super initialize.
	writeMutex := Semaphore forMutualExclusion
]

{ #category : 'running' }
MCPStdioServerTransport >> runOnInputStream: aReadStream outputStream: aWriteStream [

	^ self
		  runOnLineReadBlock: [
			  aReadStream atEnd
				  ifTrue: [ nil ]
				  ifFalse: [ aReadStream nextLine ] ]
		  writeLineBlock: [ :jsonLine |
			  writeMutex critical: [
				  aWriteStream
					  nextPutAll: jsonLine;
					  lf;
					  flush ] ]
]

{ #category : 'running' }
MCPStdioServerTransport >> runOnLineBytesReadBlock: readBytesBlock writeLineBlock: writeLineBlock [

	| lineBytes responseLine |
	[ (lineBytes := readBytesBlock value) notNil ] whileTrue: [
		lineBytes notEmpty ifTrue: [
			responseLine := server handleStdioLineBytes: lineBytes.
			responseLine ifNotNil: [ writeLineBlock value: responseLine ] ] ]
]

{ #category : 'running' }
MCPStdioServerTransport >> runOnLineReadBlock: readLineBlock writeLineBlock: writeLineBlock [

	| line responseLine |
	[ (line := readLineBlock value) notNil ] whileTrue: [
		| trimmed |
		trimmed := line trimBoth.
		trimmed notEmpty ifTrue: [
			responseLine := server handleStdioLine: trimmed.
			responseLine ifNotNil: [ writeLineBlock value: responseLine ] ] ]
]

{ #category : 'accessing' }
MCPStdioServerTransport >> server [

	^ server
]

{ #category : 'accessing' }
MCPStdioServerTransport >> server: anMCPServer [

	server := anMCPServer
]

{ #category : 'running' }
MCPStdioServerTransport >> startOnStandardIOQuitOnEof: quitBoolean [

	| posix mcpOutFd writeWorker reader |
	posix := MCPPosixSyncLibrary uniqueInstance.
	mcpOutFd := posix cDup: 1.
	mcpOutFd < 0 ifTrue: [
		MCPError signalInternalError: 'dup(1) failed while initializing MCP stdio transport.' ].
	posix setCloseOnExec: mcpOutFd.
	"Redirect OS stdout (fd 1) to stderr (fd 2) BEFORE any further output so Transcript/eval/printf never touch mcpOutFd."
	posix cDup2: 2 to: 1.
	writeWorker := TFWorker named: 'MCP-Server-Stdout'.
	reader := MCPPosixBlockingReader
		          onFd: 0
		          workerName: 'MCP-Server-Stdin'
		          ownsFd: false.
	[
		self
			runOnLineBytesReadBlock: [ reader nextLineBytes ]
			writeLineBlock: [ :jsonLine |
				| frameBytes |
				frameBytes := (jsonLine , String lf) utf8Encoded.
				writeMutex critical: [
					posix
						writeAllBytes: frameBytes
						toFd: mcpOutFd
						onWorker: writeWorker ] ] ]
		ensure: [
			reader close.
			[ posix cClose: mcpOutFd ] on: Error do: [ ].
			[ writeWorker release ] on: Error do: [ ] ].
	quitBoolean ifTrue: [ Smalltalk snapshot: false andQuit: true ]
]
