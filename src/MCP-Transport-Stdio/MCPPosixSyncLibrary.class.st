"
I provide POSIX system calls (`pipe`, `fcntl` `FD_CLOEXEC`, `dup`, `dup2`, `close`, `kill`, `waitpid`, `posix_spawnp`) via UnifiedFFI `LibC` across Pharo 12 to 15 on Linux and macOS, plus resolved `TFExternalFunction` handles for `read(2)` and `write(2)` so per-descriptor `TFWorker` OS threads can execute blocking pipe I/O concurrently without ever blocking the Pharo VM scheduler or sharing a single worker thread.
"
Class {
	#name : 'MCPPosixSyncLibrary',
	#superclass : 'FFILibrary',
	#classInstVars : [
		'readExternalFunction',
		'writeExternalFunction'
	],
	#category : 'MCP-Transport-Stdio',
	#package : 'MCP-Transport-Stdio'
}

{ #category : 'testing' }
MCPPosixSyncLibrary class >> isSubprocessAvailable [
	"Answer true only on native POSIX runtimes where LibC provides posix_spawnp(3) (false on Windows and Emscripten WebAssembly)."

	| isWin addr |
	isWin := [ OSPlatform current isWindows ] on: Error do: [ false ].
	isWin ifTrue: [ ^ false ].
	addr := [
		        ExternalAddress
			        loadSymbol: 'posix_spawnp'
			        module: self uniqueInstance libraryName ]
		        on: Error
		        do: [ nil ].
	^ addr notNil and: [ addr isNull not ]
]

{ #category : 'ffi-functions' }
MCPPosixSyncLibrary class >> resolvedReadExternalFunction [

	(readExternalFunction notNil and: [
		 ([ readExternalFunction isNull not ] on: Error do: [ true ]) ]) ifTrue: [
		^ readExternalFunction ].
	[ self uniqueInstance cReadTemplate: -1 buffer: ExternalAddress null count: 0 ]
		on: Error
		do: [ ].
	readExternalFunction := (self >> #cReadTemplate:buffer:count:) literals
		                        detect: [ :lit | lit class name = #TFExternalFunction ]
		                        ifNone: [
			                        MCPError signalInternalError:
				                        'Unable to resolve TFExternalFunction for POSIX read(2).' ].
	^ readExternalFunction
]

{ #category : 'ffi-functions' }
MCPPosixSyncLibrary class >> resolvedWriteExternalFunction [

	(writeExternalFunction notNil and: [
		 ([ writeExternalFunction isNull not ] on: Error do: [ true ]) ]) ifTrue: [
		^ writeExternalFunction ].
	[ self uniqueInstance cWrite: -1 buffer: ExternalAddress null count: 0 ]
		on: Error
		do: [ ].
	writeExternalFunction := (self >> #cWrite:buffer:count:) literals
		                         detect: [ :lit | lit class name = #TFExternalFunction ]
		                         ifNone: [
			                         MCPError signalInternalError:
				                         'Unable to resolve TFExternalFunction for POSIX write(2).' ].
	^ writeExternalFunction
]

{ #category : 'operations' }
MCPPosixSyncLibrary >> allocateUtf8CString: aString [
	"Allocate a NUL-terminated UTF-8 C string on the heap (safe for non-Latin-1 WideString on Pharo 12–15)."

	| bytes ptr |
	bytes := aString asString utf8Encoded.
	ptr := ExternalAddress allocate: bytes size + 1.
	1 to: bytes size do: [ :i | ptr unsignedByteAt: i put: (bytes at: i) ].
	ptr unsignedByteAt: bytes size + 1 put: 0.
	^ ptr
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cClose: fd [

	^ self ffiCall: #( int close(int fd) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cDup2: oldFd to: newFd [

	^ self ffiCall: #( int dup2(int oldFd, int newFd) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cDup: oldFd [

	^ self ffiCall: #( int dup(int oldFd) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cFcntl: fd cmd: cmd arg: arg [

	^ self ffiCall: #( int fcntl(int fd, int cmd, int arg) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cKill: pid signal: sig [

	^ self ffiCall: #( int kill(int pid, int sig) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cPipe: twoIntBuffer [

	^ self ffiCall: #( int pipe(void *twoIntBuffer) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cReadTemplate: fd buffer: extPtr count: maxBytes [

	^ self ffiCall: #( long read(int fd, void *extPtr, ulong maxBytes) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cSpawnActionsAddClose: actionsPtr fd: fd [

	^ self ffiCall: #( int posix_spawn_file_actions_addclose(void *actionsPtr, int fd) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cSpawnActionsAddDup2: actionsPtr fd: fd newFd: newFd [

	^ self ffiCall: #( int posix_spawn_file_actions_adddup2(void *actionsPtr, int fd, int newFd) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cSpawnActionsDestroy: actionsPtr [

	^ self ffiCall: #( int posix_spawn_file_actions_destroy(void *actionsPtr) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cSpawnActionsInit: actionsPtr [

	^ self ffiCall: #( int posix_spawn_file_actions_init(void *actionsPtr) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cSpawnpPid: pidOutPtr file: filePtr actions: actionsPtr attr: attrPtr argv: argvPtr envp: envpPtr [

	^ self ffiCall: #( int posix_spawnp(void *pidOutPtr, void *filePtr, void *actionsPtr, void *attrPtr, void *argvPtr, void *envpPtr) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cWaitpid: pid status: statusPtr options: options [

	^ self ffiCall: #( int waitpid(int pid, void *statusPtr, int options) )
]

{ #category : 'primitives - posix' }
MCPPosixSyncLibrary >> cWrite: fd buffer: extPtr count: byteCount [

	^ self ffiCall: #( long write(int fd, void *extPtr, ulong byteCount) )
]

{ #category : 'operations' }
MCPPosixSyncLibrary >> createPipePair [
	"Answer `{ readFd . writeFd }` with `FD_CLOEXEC` set on both descriptors so subsequent spawned children never inherit parent pipes."

	| buf rc r w |
	buf := ExternalAddress allocate: 8.
	[
		rc := self cPipe: buf.
		rc = 0 ifFalse: [
			MCPError signalInternalError: 'POSIX pipe(2) failed with rc=' , rc printString ].
		r := buf signedLongAt: 1.
		w := buf signedLongAt: 5.
		self setCloseOnExec: r.
		self setCloseOnExec: w ]
		ensure: [ buf free ].
	^ { r. w }
]

{ #category : 'accessing - platform' }
MCPPosixSyncLibrary >> macLibraryName [

	^ LibC uniqueInstance macLibraryName
]

{ #category : 'operations' }
MCPPosixSyncLibrary >> setCloseOnExec: fdInteger [
	"F_SETFD = 2, FD_CLOEXEC = 1 on both Linux and macOS."

	fdInteger >= 0 ifFalse: [ ^ self ].
	[ self cFcntl: fdInteger cmd: 2 arg: 1 ] on: Error do: [ ]
]

{ #category : 'accessing - platform' }
MCPPosixSyncLibrary >> unix64LibraryName [

	^ LibC uniqueInstance unix64LibraryName
]

{ #category : 'operations' }
MCPPosixSyncLibrary >> writeAllBytes: aByteArray toFd: fdInteger [

	^ self writeAllBytes: aByteArray toFd: fdInteger onWorker: nil
]

{ #category : 'operations' }
MCPPosixSyncLibrary >> writeAllBytes: aByteArray toFd: fdInteger onWorker: aTFWorkerOrNil [
	"Write all bytes to `fdInteger` using a C-heap buffer. When `aTFWorkerOrNil` is supplied, dispatches `write(2)` on that dedicated OS thread so writing large payloads to a paused pipe never freezes the Pharo VM scheduler.
	Only frees `extPtr` after the native `write(2)` call has actually returned (`callCompleted == true`) to prevent C use-after-free if the calling Smalltalk process is ever terminated externally."

	| total extPtr offset remaining written writeFn callCompleted |
	total := aByteArray size.
	total = 0 ifTrue: [ ^ 0 ].
	writeFn := aTFWorkerOrNil ifNotNil: [ self class resolvedWriteExternalFunction ].
	extPtr := ExternalAddress allocate: total.
	callCompleted := true.
	[
		1 to: total do: [ :i | extPtr unsignedByteAt: i put: (aByteArray at: i) ].
		offset := 0.
		[ offset < total ] whileTrue: [
			remaining := total - offset.
			callCompleted := false.
			written := aTFWorkerOrNil
				           ifNil: [
					           self
						           cWrite: fdInteger
						           buffer: extPtr + offset
						           count: remaining ]
				           ifNotNil: [
					           aTFWorkerOrNil
						           invokeFunction: writeFn
						           withArguments: {
								           fdInteger.
								           (extPtr + offset).
								           remaining } ].
			callCompleted := true.
			written <= 0 ifTrue: [
				MCPError signalInternalError:
					'POSIX write(2) failed on fd ' , fdInteger printString ].
			offset := offset + written ] ]
		ensure: [
			callCompleted ifTrue: [
				[ extPtr free ] on: Error do: [ ] ] ].
	^ total
]
