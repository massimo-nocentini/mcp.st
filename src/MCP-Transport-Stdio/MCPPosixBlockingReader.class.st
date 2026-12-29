"
I read newline-delimited JSON-RPC frames from a blocking POSIX file descriptor (`stdin` fd 0 or a child subprocess's `stdout` pipe) by dispatching `MCPPosixSyncLibrary resolvedReadExternalFunction` directly onto my OWN dedicated per-instance `TFWorker` OS thread, using a C-heap `ExternalAddress` buffer (immune to Spur64 GC object movement during `read(2)`).

- Unlike standard `self ffiCall:` methods (which compile `ffiLibrary uniqueInstance runner` as a method literal and accidentally share a single OS thread across all instances), `invokeFunction:withArguments:` binds every open descriptor to its own independent `TFWorker` OS pthread.
- `cBuffer` and `worker` are freed safely after any in-flight `read(2)` returns, preventing C use-after-free on concurrent `close`.
"
Class {
	#name : 'MCPPosixBlockingReader',
	#superclass : 'Object',
	#instVars : [
		'fd',
		'ownsFd',
		'workerName',
		'worker',
		'cBuffer',
		'bufferSize',
		'pendingBytes',
		'eof',
		'closed',
		'inFlight',
		'stateMutex'
	],
	#category : 'MCP-Transport-Stdio',
	#package : 'MCP-Transport-Stdio'
}

{ #category : 'instance creation' }
MCPPosixBlockingReader class >> onFd: fdInteger workerName: aNameString ownsFd: ownsBoolean [

	^ self new
		  initializeFd: fdInteger
		  workerName: aNameString
		  ownsFd: ownsBoolean;
		  yourself
]

{ #category : 'lifecycle' }
MCPPosixBlockingReader >> close [

	| fdToClose shouldFreeNow |
	fdToClose := -1.
	shouldFreeNow := false.
	stateMutex critical: [
		closed == true ifTrue: [ ^ self ].
		closed := true.
		(ownsFd == true and: [ fd notNil and: [ fd >= 0 ] ]) ifTrue: [
			fdToClose := fd.
			fd := -1 ].
		shouldFreeNow := inFlight == false ].
	fdToClose >= 0 ifTrue: [
		[ MCPPosixSyncLibrary uniqueInstance cClose: fdToClose ] on: Error do: [ ] ].
	shouldFreeNow ifTrue: [ self releaseNativeResources ]
]

{ #category : 'private' }
MCPPosixBlockingReader >> extractBufferedLineBytesIfPresent [

	| lfIndex lineLen lineBytes nextRemaining |
	lfIndex := pendingBytes indexOf: 10.
	lfIndex = 0 ifTrue: [ ^ nil ].
	lineLen := lfIndex - 1.
	(lineLen > 0 and: [ (pendingBytes at: lineLen) = 13 ]) ifTrue: [
		lineLen := lineLen - 1 ].
	lineBytes := lineLen > 0
		             ifTrue: [ pendingBytes copyFrom: 1 to: lineLen ]
		             ifFalse: [ #[  ] ].
	nextRemaining := lfIndex < pendingBytes size
		                 ifTrue: [ pendingBytes copyFrom: lfIndex + 1 to: pendingBytes size ]
		                 ifFalse: [ #[  ] ].
	pendingBytes := nextRemaining.
	^ lineBytes
]

{ #category : 'initialization' }
MCPPosixBlockingReader >> initializeFd: fdInteger workerName: aNameString ownsFd: ownsBoolean [

	fd := fdInteger.
	workerName := aNameString.
	ownsFd := ownsBoolean == true.
	bufferSize := 16384.
	cBuffer := ExternalAddress allocate: bufferSize.
	pendingBytes := #[  ].
	eof := false.
	closed := false.
	inFlight := false.
	stateMutex := Semaphore forMutualExclusion
]

{ #category : 'reading' }
MCPPosixBlockingReader >> nextLine [
	"Read and answer the next UTF-8 String line, or `nil` at EOF."

	| bytes |
	bytes := self nextLineBytes.
	^ bytes ifNotNil: [ bytes utf8Decoded ]
]

{ #category : 'reading' }
MCPPosixBlockingReader >> nextLineBytes [
	"Read and answer the next raw ByteArray line (without trailing CR/LF), or `nil` at EOF.
	`cBuffer` and `worker` are freed ONLY when the OS `read(2)` call has actually returned (`normalReturn == true`), never while a C syscall is still blocked on an inherited grandchild pipe."

	| lineBytes activeFd activeBuf activeWorker readFn n normalReturn chunk trailing shouldFreeAfter |
	readFn := MCPPosixSyncLibrary resolvedReadExternalFunction.
	[ self isClosed ] whileFalse: [
		lineBytes := self extractBufferedLineBytesIfPresent.
		lineBytes ifNotNil: [ ^ lineBytes ].
		eof ifTrue: [
			pendingBytes isEmpty ifTrue: [ ^ nil ].
			trailing := pendingBytes.
			pendingBytes := #[  ].
			^ trailing ].
		activeFd := -1.
		activeBuf := nil.
		activeWorker := nil.
		stateMutex critical: [
			(closed == false and: [ fd >= 0 and: [ cBuffer notNil and: [ cBuffer isNull not ] ] ])
				ifTrue: [
					inFlight := true.
					activeFd := fd.
					activeBuf := cBuffer.
					activeWorker := self runner ] ].
		activeFd < 0 ifTrue: [ ^ nil ].
		n := -1.
		normalReturn := false.
		[
			n := activeWorker
				     invokeFunction: readFn
				     withArguments: {
						     activeFd.
						     activeBuf.
						     bufferSize }.
			normalReturn := true ]
			ensure: [
				normalReturn
					ifTrue: [
						shouldFreeAfter := false.
						stateMutex critical: [
							inFlight := false.
							shouldFreeAfter := closed == true ].
						shouldFreeAfter ifTrue: [ self releaseNativeResources ] ]
					ifFalse: [
						"Process was externally terminated while C read(2) is still blocked; detach references so nobody frees activeBuf under C."
						stateMutex critical: [
							cBuffer := nil.
							worker := nil ] ] ].
		self isClosed ifTrue: [ ^ nil ].
		n <= 0
			ifTrue: [ eof := true ]
			ifFalse: [
				chunk := ByteArray new: n.
				1 to: n do: [ :i | chunk at: i put: (activeBuf unsignedByteAt: i) ].
				pendingBytes := pendingBytes , chunk ] ].
	^ nil
]

{ #category : 'testing' }
MCPPosixBlockingReader >> isClosed [

	^ stateMutex critical: [ closed == true ]
]

{ #category : 'private' }
MCPPosixBlockingReader >> releaseNativeResources [

	| bufToFree workerToRelease |
	bufToFree := nil.
	workerToRelease := nil.
	stateMutex critical: [
		bufToFree := cBuffer.
		cBuffer := nil.
		workerToRelease := worker.
		worker := nil ].
	(bufToFree notNil and: [ bufToFree isNull not ]) ifTrue: [
		[ bufToFree free ] on: Error do: [ ] ].
	workerToRelease ifNotNil: [
		[ workerToRelease release ] on: Error do: [ ] ]
]

{ #category : 'accessing - ffi' }
MCPPosixBlockingReader >> runner [

	^ worker ifNil: [ worker := TFWorker named: workerName ]
]
