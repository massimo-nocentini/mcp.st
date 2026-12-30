"
I spawn a local stdio MCP server subprocess using POSIX `pipe(2)` (`FD_CLOEXEC`) + `posix_spawnp(3)` (`MCPPosixSyncLibrary`) and run BOTH `write(2)` and `read(2)` on dedicated per-child `TFWorker` OS threads so neither waiting on a child reply nor writing large payloads to a paused child ever freezes the Pharo VM scheduler or delays sibling subprocesses.
"
Class {
	#name : 'MCPSubprocessClientTransport',
	#superclass : 'MCPClientTransport',
	#instVars : [
		'executable',
		'arguments',
		'environmentOverrides',
		'childPid',
		'stdinWriteFd',
		'stdinWriteWorker',
		'stdoutReader',
		'timeoutMilliseconds',
		'ioMutex',
		'writeInFlight',
		'connectionGeneration'
	],
	#category : 'MCP-Transport-Stdio',
	#package : 'MCP-Transport-Stdio'
}

{ #category : 'instance creation' }
MCPSubprocessClientTransport class >> command: executableString arguments: anArgArray [

	^ self new
		  executable: executableString;
		  arguments: anArgArray;
		  yourself
]

{ #category : 'testing' }
MCPSubprocessClientTransport class >> isSupportedOnCurrentPlatform [

	^ MCPPosixSyncLibrary isSubprocessAvailable
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> arguments [

	^ arguments
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> arguments: anArray [

	arguments := (anArray collect: #asString) asArray
]

{ #category : 'private' }
MCPSubprocessClientTransport >> buildEnvironmentStrings [

	| envDict list |
	envDict := Dictionary new.
	[
		OSEnvironment current keysAndValuesDo: [ :k :v |
			envDict at: k asString put: v asString ] ]
		on: Error
		do: [ ].
	environmentOverrides keysAndValuesDo: [ :k :v |
		envDict at: k asString put: v asString ].
	list := OrderedCollection new: envDict size.
	envDict keysAndValuesDo: [ :k :v | list add: k , '=' , v ].
	^ list asArray
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> childPid [

	^ childPid
]

{ #category : 'lifecycle' }
MCPSubprocessClientTransport >> close [

	| posix statusBuf reaped workerToRelease hadOpenResources |
	posix := MCPPosixSyncLibrary uniqueInstance.
	hadOpenResources := (stdinWriteFd notNil and: [ stdinWriteFd >= 0 ])
		                    or: [ stdoutReader notNil or: [ childPid notNil and: [ childPid > 0 ] ] ].
	hadOpenResources ifTrue: [
		connectionGeneration := (connectionGeneration ifNil: [ 0 ]) + 1 ].
	(stdinWriteFd notNil and: [ stdinWriteFd >= 0 ]) ifTrue: [
		[ posix cClose: stdinWriteFd ] on: Error do: [ ].
		stdinWriteFd := -1 ].
	workerToRelease := stdinWriteWorker.
	stdinWriteWorker := nil.
	stdoutReader ifNotNil: [
		| rdr |
		rdr := stdoutReader.
		stdoutReader := nil.
		rdr close ].
	(childPid notNil and: [ childPid > 0 ]) ifTrue: [
		| pidToReap |
		pidToReap := childPid.
		childPid := nil.
		statusBuf := ExternalAddress allocate: 8.
		[
			reaped := posix cWaitpid: pidToReap status: statusBuf options: 1. "WNOHANG"
			reaped = 0 ifTrue: [
				[ posix cKill: pidToReap signal: 15 ] on: Error do: [ ].
				(Delay forMilliseconds: 50) wait.
				reaped := posix cWaitpid: pidToReap status: statusBuf options: 1.
				reaped = 0 ifTrue: [
					[ posix cKill: pidToReap signal: 9 ] on: Error do: [ ].
					[ posix cWaitpid: pidToReap status: statusBuf options: 0 ] on: Error do: [ ] ] ] ]
			ensure: [ statusBuf free ] ].
	workerToRelease ifNotNil: [
		[ workerToRelease release ] on: Error do: [ ] ]
]

{ #category : 'testing' }
MCPSubprocessClientTransport >> connectionGeneration [

	^ connectionGeneration ifNil: [ connectionGeneration := 0 ]
]

{ #category : 'private' }
MCPSubprocessClientTransport >> ensureSpawned [

	| posix inPipe outPipe actions actionsReady pidBuf execPtr argvStrings envStrings allocatedStrings argvPtr envpPtr ptrSize rc |
	(childPid notNil and: [ childPid > 0 ]) ifTrue: [ ^ self ].
	self class isSupportedOnCurrentPlatform ifFalse: [
		MCPError signalInternalError:
			'POSIX subprocess stdio MCP transport is unavailable on this runtime (e.g. WebAssembly); use MCPLoopbackTransport or MCPStreamableHttpClientTransport.' ].
	(executable isNil or: [ executable isEmpty ]) ifTrue: [
		MCPError signalInvalidParams: 'MCPSubprocessClientTransport requires an executable.' ].
	posix := MCPPosixSyncLibrary uniqueInstance.
	inPipe := posix createPipePair.
	outPipe := posix createPipePair.
	ptrSize := ExternalAddress wordSize.
	actions := ExternalAddress allocate: 256.
	1 to: 256 do: [ :i | actions unsignedByteAt: i put: 0 ].
	actionsReady := false.
	pidBuf := ExternalAddress allocate: 8.
	allocatedStrings := OrderedCollection new.
	argvStrings := { executable } , arguments.
	envStrings := self buildEnvironmentStrings.
	argvPtr := ExternalAddress allocate: (argvStrings size + 1) * ptrSize.
	envpPtr := ExternalAddress allocate: (envStrings size + 1) * ptrSize.
	[
		(posix cSpawnActionsInit: actions) = 0 ifFalse: [
			MCPError signalInternalError: 'posix_spawn_file_actions_init failed.' ].
		actionsReady := true.
		posix cSpawnActionsAddDup2: actions fd: inPipe first newFd: 0.
		posix cSpawnActionsAddDup2: actions fd: outPipe second newFd: 1.
		posix cSpawnActionsAddClose: actions fd: inPipe first.
		posix cSpawnActionsAddClose: actions fd: inPipe second.
		posix cSpawnActionsAddClose: actions fd: outPipe first.
		posix cSpawnActionsAddClose: actions fd: outPipe second.
		execPtr := posix allocateUtf8CString: executable.
		allocatedStrings add: execPtr.
		argvStrings withIndexDo: [ :str :idx |
			| cStr |
			cStr := posix allocateUtf8CString: str.
			allocatedStrings add: cStr.
			argvPtr pointerAt: (idx - 1) * ptrSize + 1 put: cStr ].
		argvPtr pointerAt: argvStrings size * ptrSize + 1 put: ExternalAddress null.
		envStrings withIndexDo: [ :str :idx |
			| cStr |
			cStr := posix allocateUtf8CString: str.
			allocatedStrings add: cStr.
			envpPtr pointerAt: (idx - 1) * ptrSize + 1 put: cStr ].
		envpPtr pointerAt: envStrings size * ptrSize + 1 put: ExternalAddress null.
		rc := posix
			      cSpawnpPid: pidBuf
			      file: execPtr
			      actions: actions
			      attr: ExternalAddress null
			      argv: argvPtr
			      envp: envpPtr.
		rc = 0 ifFalse: [
			posix cClose: inPipe first.
			posix cClose: inPipe second.
			posix cClose: outPipe first.
			posix cClose: outPipe second.
			MCPError signalInternalError:
				'posix_spawnp failed for ''' , executable , ''' with errno=' , rc printString ].
		childPid := pidBuf signedLongAt: 1.
		posix cClose: inPipe first.
		posix cClose: outPipe second.
		stdinWriteFd := inPipe second.
		stdinWriteWorker := TFWorker named: 'MCP-Subprocess-Stdin-' , childPid printString.
		stdoutReader := MCPPosixBlockingReader
			                onFd: outPipe first
			                workerName: 'MCP-Subprocess-Stdout-' , childPid printString
			                ownsFd: true ]
		ensure: [
			actionsReady ifTrue: [ [ posix cSpawnActionsDestroy: actions ] on: Error do: [ ] ].
			actions free.
			pidBuf free.
			argvPtr free.
			envpPtr free.
			allocatedStrings do: [ :ptr | [ ptr free ] on: Error do: [ ] ] ]
]

{ #category : 'configuring' }
MCPSubprocessClientTransport >> environmentAt: aKey put: aValue [

	environmentOverrides at: aKey asString put: aValue asString
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> executable [

	^ executable
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> executable: aString [

	executable := aString
]

{ #category : 'private' }
MCPSubprocessClientTransport >> handleServerRequest: requestDict [

	| reqId method reply rawJson |
	reqId := requestDict at: 'id' ifAbsent: [ nil ].
	method := requestDict at: 'method' ifAbsent: [ '' ].
	reply := method = 'ping'
		         ifTrue: [ MCPJsonRpcMessage resultResponseForId: reqId result: OrderedDictionary new ]
		         ifFalse: [
			         MCPJsonRpcMessage
				         errorResponseForId: reqId
				         code: -32601
				         message: 'Client does not implement method: ' , method asString
				         data: nil ].
	rawJson := self jsonCodec encode: reply.
	[ self writeFrameBytes: (rawJson , String lf) utf8Encoded ] on: Error do: [ ]
]

{ #category : 'initialization' }
MCPSubprocessClientTransport >> initialize [

	super initialize.
	arguments := #(  ).
	environmentOverrides := OrderedDictionary new.
	stdinWriteFd := -1.
	timeoutMilliseconds := 65000.
	ioMutex := Semaphore forMutualExclusion.
	writeInFlight := false.
	connectionGeneration := 0
]

{ #category : 'testing' }
MCPSubprocessClientTransport >> isRunning [

	^ childPid notNil and: [ childPid > 0 ]
]

{ #category : 'private' }
MCPSubprocessClientTransport >> performWithTimeoutMs: msInteger description: descString onCleanup: cleanupBlock block: aZeroArgBlock [
	"Run `aZeroArgBlock` in a helper process without EVER calling `proc terminate` on timeout.
	Terminating a Smalltalk process while its dedicated `TFWorker` OS pthread is blocked in C `read(2)` or `write(2)` would unwind `ensure:` early and free C buffers before the kernel syscall returns (e.g. when a grandchild holds the pipe open). Instead, on timeout we close the transport and let `proc` finish naturally and run `cleanupBlock` only after the native call returns."

	| done resultBox errorBox timedOutLock timedOutFlag |
	(msInteger isNil or: [ msInteger <= 0 ]) ifTrue: [
		^ [ aZeroArgBlock value ] ensure: [ cleanupBlock ifNotNil: [ cleanupBlock value ] ] ].
	done := Semaphore new.
	resultBox := Array new: 1.
	errorBox := Array new: 1.
	timedOutLock := Semaphore forMutualExclusion.
	timedOutFlag := false.
	DefaultExecutionEnvironment instance beActiveDuring: [
		[
			[
				[ resultBox at: 1 put: aZeroArgBlock value ]
					on: Error
					do: [ :ex | errorBox at: 1 put: ex ] ]
				ensure: [
					cleanupBlock ifNotNil: [ [ cleanupBlock value ] on: Error do: [ ] ].
					done signal ] ]
			forkAt: Processor activePriority
			named: 'MCP Subprocess I/O: ' , descString ].
	(done waitTimeoutMilliseconds: msInteger) ifTrue: [
		timedOutLock critical: [ timedOutFlag := true ].
		self closeWithoutReleasingWriteWorker.
		MCPError signalInternalError:
			'Timed out (' , msInteger printString , ' ms) during ' , descString
			, ' on subprocess ''' , executable , '''.' ].
	(errorBox at: 1) ifNotNil: [ :ex |
		self close.
		(ex isKindOf: MCPError) ifTrue: [
			MCPError
				signalCode: ex code
				message: ex messageText
				httpStatus: ex httpStatusCode
				data: ex data ].
		MCPError signalInternalError: ex class name , ': ' , (ex messageText ifNil: [ '' ]) ].
	^ resultBox at: 1
]

{ #category : 'private' }
MCPSubprocessClientTransport >> closeWithoutReleasingWriteWorker [
	"Close descriptors and terminate child without releasing `stdinWriteWorker` prematurely while an abandoned write thread may still be unwinding."

	| savedWorker |
	savedWorker := stdinWriteWorker.
	stdinWriteWorker := nil.
	self close.
	savedWorker ifNotNil: [ stdinWriteWorker := savedWorker ]
]

{ #category : 'private' }
MCPSubprocessClientTransport >> readNextFrameDictionaryWithDeadline: deadlineMs [

	| remaining rdr lineBytes lineStr |
	remaining := deadlineMs - Time millisecondClockValue.
	remaining <= 0 ifTrue: [
		self close.
		MCPError signalInternalError:
			'Timed out awaiting JSON-RPC response from subprocess ''' , executable , '''.' ].
	rdr := stdoutReader.
	rdr ifNil: [
		MCPError signalInternalError:
			'MCP subprocess ''' , executable , ''' stdout is closed.' ].
	lineBytes := self
		             performWithTimeoutMs: remaining
		             description: 'stdout read'
		             onCleanup: nil
		             block: [ rdr nextLineBytes ].
	lineBytes ifNil: [
		self close.
		MCPError signalInternalError:
			'MCP subprocess ''' , executable , ''' closed stdout unexpectedly.' ].
	lineStr := [ lineBytes utf8Decoded trimBoth ]
		           on: Error
		           do: [ :e |
			           self close.
			           MCPError signalParseError:
				           'Subprocess emitted invalid UTF-8 on stdout: ' , e class name ].
	lineStr isEmpty ifTrue: [ ^ nil ].
	^ [ self jsonCodec decode: lineStr ]
		  on: Error
		  do: [ :decodeErr |
			  self close.
			  decodeErr pass ]
]

{ #category : 'sending' }
MCPSubprocessClientTransport >> sendDictionary: aPayloadDictionary headers: aHeadersDictionary [

	(aPayloadDictionary includesKey: 'id') ifFalse: [
		| rawJson completedNormally |
		rawJson := self jsonCodec encode: aPayloadDictionary.
		^ ioMutex critical: [
			  completedNormally := false.
			  [
				  self ensureSpawned.
				  self writeFrameBytes: (rawJson , String lf) utf8Encoded.
				  completedNormally := true ]
				  ifCurtailed: [
					  completedNormally ifFalse: [
						  [
							  writeInFlight == true
								  ifTrue: [ self closeWithoutReleasingWriteWorker ]
								  ifFalse: [ self close ] ]
							  on: Error
							  do: [ ] ] ].
			  nil ] ].
	^ self
		  sendRequestDictionary: aPayloadDictionary
		  expectedId: (aPayloadDictionary at: 'id')
		  headers: aHeadersDictionary
]

{ #category : 'sending' }
MCPSubprocessClientTransport >> sendJson: aJsonString headers: aHeadersDictionary [

	| decoded |
	decoded := self jsonCodec decode: aJsonString.
	^ (self sendDictionary: decoded headers: aHeadersDictionary)
		  ifNotNil: [ :respDict | self jsonCodec encode: respDict ]
]

{ #category : 'sending' }
MCPSubprocessClientTransport >> sendRequestDictionary: aPayloadDictionary expectedId: expectedId headers: aHeadersDictionary [

	| rawJson completedNormally responseFrame deadline frame |
	rawJson := self jsonCodec encode: aPayloadDictionary.
	^ ioMutex critical: [
		  completedNormally := false.
		  responseFrame := nil.
		  [
			  self ensureSpawned.
			  self writeFrameBytes: (rawJson , String lf) utf8Encoded.
			  deadline := Time millisecondClockValue + timeoutMilliseconds.
			  [ responseFrame isNil ] whileTrue: [
				  frame := self readNextFrameDictionaryWithDeadline: deadline.
				  frame isDictionary ifTrue: [
					  (frame includesKey: 'method')
						  ifTrue: [
							  (frame includesKey: 'id')
								  ifTrue: [ self handleServerRequest: frame ]
								  ifFalse: [ self handleServerNotification: frame ] ]
						  ifFalse: [
							  (frame includesKey: 'id') ifTrue: [
								  | respId |
								  respId := frame at: 'id'.
								  (respId = expectedId or: [
									   respId isNil and: [ frame includesKey: 'error' ] ]) ifTrue: [
									  responseFrame := frame ] ] ] ] ].
			  completedNormally := true ]
			  ifCurtailed: [
				  completedNormally ifFalse: [
					  [
						  writeInFlight == true
							  ifTrue: [ self closeWithoutReleasingWriteWorker ]
							  ifFalse: [ self close ] ]
						  on: Error
						  do: [ ] ] ].
		  responseFrame ]
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> timeoutMilliseconds [

	^ timeoutMilliseconds
]

{ #category : 'accessing' }
MCPSubprocessClientTransport >> timeoutMilliseconds: anInteger [

	timeoutMilliseconds := anInteger
]

{ #category : 'private' }
MCPSubprocessClientTransport >> writeFrameBytes: aByteArray [

	| fd worker |
	fd := stdinWriteFd.
	worker := stdinWriteWorker.
	(fd isNil or: [ fd < 0 or: [ worker isNil ] ]) ifTrue: [
		self close.
		MCPError signalInternalError: 'MCP subprocess stdin is closed.' ].
	writeInFlight := true.
	self
		performWithTimeoutMs: timeoutMilliseconds
		description: 'stdin write'
		onCleanup: [
			writeInFlight := false.
			(stdinWriteFd < 0 or: [ stdinWriteWorker ~~ worker ]) ifTrue: [
				stdinWriteWorker == worker ifTrue: [ stdinWriteWorker := nil ].
				[ worker release ] on: Error do: [ ] ] ]
		block: [
			MCPPosixSyncLibrary uniqueInstance
				writeAllBytes: aByteArray
				toFd: fd
				onWorker: worker ]
]
