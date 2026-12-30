Class {
	#name : 'MCPStdioAndPharoToolsTest',
	#superclass : 'TestCase',
	#category : 'MCP-Tests',
	#package : 'MCP-Tests'
}

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testLivePharoToolsCapabilityProfilesWorkerSafetyAndWorkbenchUI [

	| roServer roClient roToolNames devServer devClient tempClsName compileBad compileOk testRes fullServer fullClient evalJson handle inspectJson haltRes timeoutRes presenter builder |
	"1. #readOnly profile exposes only read-only tools and blocks pharo_screenshot + pharo_eval"
	roServer := MCPPharoServer serverWithProfile: #readOnly.
	roClient := MCPClient on: (MCPLoopbackTransport on: roServer).
	roClient connect.
	roToolNames := (roClient listTools collect: [ :t | t at: 'name' ]) asSet.
	self assert: (roToolNames includes: 'pharo_search').
	self assert: (roToolNames includes: 'pharo_get_class').
	self deny: (roToolNames includes: 'pharo_screenshot').
	self deny: (roToolNames includes: 'pharo_eval').
	self deny: (roToolNames includes: 'pharo_compile_method').

	self assert: ((roServer jsonCodec decode: (roClient
				   callToolText: 'pharo_search'
				   arguments: (OrderedDictionary new at: 'query' put: 'OrderedCollection'; yourself)))
			 anySatisfy: [ :n | n includesSubstring: 'OrderedCollection' ]).
	self assert: ((roClient readResource: 'pharo://class/OrderedCollection') first at: 'text') notEmpty.

	"Unknown pharo://class/X in modern 2026-07-28 signals -32602 (not -32002)"
	[
		roClient readResource: 'pharo://class/NoSuchClassAnywhere999'.
		self fail ]
		on: MCPError
		do: [ :err | self assert: err code equals: -32602 ].

	"Halt inside a resource or prompt handler is isolated and returns -32603 instead of crashing VM"
	roServer addResource: (MCPResource
			 uri: 'pharo://test/halt'
			 name: 'HaltRes'
			 mimeType: 'text/plain'
			 readBlock: [ Halt now ]).
	self should: [ roClient readResource: 'pharo://test/halt' ] raise: MCPError.

	self
		should: [
			roClient
				callTool: 'pharo_eval'
				arguments: (OrderedDictionary new at: 'expression' put: '3 + 4'; yourself) ]
		raise: MCPError.

	"2. #development profile supports class definition (preserving existing slots/superclass), undeclared-checked compilation, screenshot, and in-image SUnit execution"
	devServer := MCPPharoServer serverWithProfile: #development.
	devClient := MCPClient on: ((MCPLoopbackTransport on: devServer)
			              authToken: devServer authToken;
			              yourself).
	devClient connect.
	self assert: (((devClient
			   callTool: 'pharo_screenshot'
			   arguments: OrderedDictionary new) at: 'content') first at: 'mimeType') equals: 'image/png'.
	tempClsName := 'MCPTempDynamicFixtureClass'.
	[
		devClient
			callToolText: 'pharo_define_class'
			arguments: (OrderedDictionary new
					 at: 'className' put: tempClsName;
					 at: 'superclassName' put: 'Error';
					 at: 'slots' put: #( 'alphaSlot' 'betaSlot' );
					 at: 'packageName' put: 'MCP-Tests-TempPkg';
					 yourself).
		self assert: (Smalltalk globals includesKey: tempClsName asSymbol).
		"Re-calling pharo_define_class with only className preserves superclass, slots, and package (H8)"
		devClient
			callToolText: 'pharo_define_class'
			arguments: (OrderedDictionary new at: 'className' put: tempClsName; yourself).
		self assert: (Smalltalk globals at: tempClsName asSymbol) superclass equals: Error.
		self
			assert: ((Smalltalk globals at: tempClsName asSymbol) instVarNames collect: #asString) asArray
			equals: #( 'alphaSlot' 'betaSlot' ).

		"Re-calling pharo_define_class on a non-default VariableLayout + tagged + traited class preserves layout, traits, slots, and tag (Turn 4 High 2)"
		Smalltalk classInstaller make: [ :b |
			b
				superclass: Object;
				name: #MCPTempVariableTaggedClass;
				layoutClass: VariableLayout;
				slots: #( #keptSlot );
				traitComposition: TComparable;
				package: 'MCP-Tests-TempPkg';
				tag: 'CustomTag' ].
		devClient
			callToolText: 'pharo_define_class'
			arguments: (OrderedDictionary new
					 at: 'className' put: 'MCPTempVariableTaggedClass';
					 at: 'classVariables' put: #( 'AddedClassVar' );
					 yourself).
		self
			assert: (Smalltalk globals at: #MCPTempVariableTaggedClass) classLayout class
			equals: VariableLayout.
		self
			assert: (((Smalltalk globals at: #MCPTempVariableTaggedClass) traitComposition traits)
					 includes: TComparable).
		self
			assert: ((Smalltalk globals at: #MCPTempVariableTaggedClass) instVarNames collect: #asString) asArray
			equals: #( 'keptSlot' ).
		self
			assert: (Smalltalk globals at: #MCPTempVariableTaggedClass) packageTag name asString
			equals: 'CustomTag'.

		"Invalid Smalltalk syntax AND undeclared variables return isError=true without crashing or polluting Undeclared"
		compileBad := devClient
			              callTool: 'pharo_compile_method'
			              arguments: (OrderedDictionary new
					               at: 'className' put: tempClsName;
					               at: 'source' put: 'broken ^ [ 1 + ';
					               yourself).
		self assert: (compileBad at: 'isError') equals: true.

		compileBad := devClient
			              callTool: 'pharo_compile_method'
			              arguments: (OrderedDictionary new
					               at: 'className' put: tempClsName;
					               at: 'source' put: 'typoVar ^ TotallyUndeclaredGlobalXYZ123';
					               yourself).
		self assert: (compileBad at: 'isError') equals: true.

		compileOk := devServer jsonCodec decode: (devClient
				              callToolText: 'pharo_compile_method'
				              arguments: (OrderedDictionary new
						               at: 'className' put: tempClsName;
						               at: 'source' put: 'answerFortyTwo ^ 42';
						               yourself)).
		self assert: (compileOk at: 'selector') equals: 'answerFortyTwo'.

		testRes := devServer jsonCodec decode: (devClient
				            callToolText: 'pharo_run_tests'
				            arguments: (OrderedDictionary new
						             at: 'className' put: 'MCPJsonAndWireTest';
						             at: 'selector' put: 'testUriTemplateMatchingAndGeminiToolDeclarationBridge';
						             yourself)).
		self assert: (testRes at: 'passedCount') equals: 1 ]
		ensure: [
			(Smalltalk globals at: #MCPTempVariableTaggedClass ifAbsent: [ nil ]) ifNotNil: [ :c |
				c removeFromSystem ].
			(Smalltalk globals at: tempClsName asSymbol ifAbsent: [ nil ]) ifNotNil: [ :c |
				c removeFromSystem ].
			(MCPPharoServer packageOrganizer packageNamed: 'MCP-Tests-TempPkg' ifAbsent: [ nil ])
				ifNotNil: [ :p | [ p removeFromSystem ] on: Error do: [ ] ] ].

	"3. #full profile supports pharo_eval + pharo_inspect handles, and isolates forked [ 1/0 ] fork errors, Halt, Error, and timeouts without quitting headless image"
	fullServer := MCPPharoServer serverWithProfile: #full.
	fullServer addTool: ((MCPTool
			  named: 'raise_halt'
			  description: 'Trigger Halt'
			  handler: [ :args | Halt now ])
			 requiredProfile: #full;
			 yourself).
	fullServer addTool: ((MCPTool
			  named: 'hang_forever'
			  description: 'Infinite loop'
			  handler: [ :args | [ true ] whileTrue: [ (Delay forMilliseconds: 10) wait ] ])
			 requiredProfile: #full;
			 timeoutMilliseconds: 80;
			 yourself).
	fullClient := MCPClient on: ((MCPLoopbackTransport on: fullServer)
			               authToken: fullServer authToken;
			               yourself).
	fullClient connect.
	evalJson := fullServer jsonCodec decode: (fullClient
			             callToolText: 'pharo_eval'
			             arguments: (OrderedDictionary new
					              at: 'expression' put: '[ 1 / 0 ] fork. 100 @ 200';
					              yourself)).
	(Delay forMilliseconds: 30) wait.
	handle := evalJson at: 'handle'.
	self assert: (evalJson at: 'printString') equals: '(100@200)'.

	inspectJson := fullServer jsonCodec decode: (fullClient
			                callToolText: 'pharo_inspect'
			                arguments: (OrderedDictionary new at: 'handle' put: handle; yourself)).
	self assert: ((inspectJson at: 'slots') at: 'x') equals: '100'.

	haltRes := fullClient callTool: 'raise_halt' arguments: OrderedDictionary new.
	self assert: (haltRes at: 'isError') equals: true.

	timeoutRes := fullClient callTool: 'hang_forever' arguments: OrderedDictionary new.
	self assert: (timeoutRes at: 'isError') equals: true.
	self assert: (((timeoutRes at: 'content') first at: 'text') includesSubstring: 'timed out').

	"4. Spec2 Workbench & Inspector extensions build cleanly"
	presenter := MCPWorkbenchPresenter new.
	builder := SpPresenter new.
	self assert: (roServer inspectionTools: builder) notNil.
	self assert: (roServer inspectionTraffic: builder) notNil.
	self assert: presenter defaultLayout notNil
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testPosixSubprocessClientDoesNotFreezeVmSchedulerWhileBlockedOnRead [

	| script ticks ticker running transport client tools echoText |
	MCPSubprocessClientTransport isSupportedOnCurrentPlatform ifFalse: [ ^ self skip ].
	"Minimal POSIX python3 stdio MCP server that sleeps 180 ms before answering tools/call, while a 15 ms Pharo ticker verifies the VM scheduler keeps ticking freely during TFWorker read(2)."
	script := 'import sys, json, time
for line in sys.stdin:
    msg = json.loads(line)
    if "id" not in msg:
        continue
    m = msg.get("method")
    if m == "server/discover":
        res = {"resultType":"complete","protocolVersions":["2026-07-28"],"serverInfo":{"name":"py-sub","version":"1.0"},"capabilities":{"tools":{}}}
    elif m == "tools/list":
        res = {"resultType":"complete","tools":[{"name":"slow_echo","description":"echo","inputSchema":{"type":"object"}}]}
    elif m == "tools/call":
        time.sleep(0.18)
        res = {"resultType":"complete","content":[{"type":"text","text":"sub:" + msg["params"]["arguments"]["msg"]}],"isError":False}
    else:
        res = {"resultType":"complete"}
    sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":res}) + "\n")
    sys.stdout.flush()
'.
	ticks := 0.
	running := true.
	ticker := [
		          [ running ] whileTrue: [
			          ticks := ticks + 1.
			          (Delay forMilliseconds: 15) wait ] ]
		          forkAt: Processor userBackgroundPriority
		          named: 'MCP Ticker Probe'.
	transport := MCPSubprocessClientTransport
		             command: 'python3'
		             arguments: { '-u'. '-c'. script }.
	client := (MCPClient on: transport)
		          useStateless2026;
		          yourself.
	[
		client connect.
		tools := client listTools.
		self assert: tools size equals: 1.
		ticks := 0.
		echoText := client
			            callToolText: 'slow_echo'
			            arguments: (OrderedDictionary new at: 'msg' put: 'nonblocking'; yourself).
		self assert: echoText equals: 'sub:nonblocking'.
		"During a 180 ms blocking child stdout read, our 15 ms ticker MUST have fired multiple times!"
		self assert: ticks >= 4 ]
		ensure: [
			running := false.
			ticker terminate.
			client close ]
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testStdioServerStreamFramingIgnoresNotificationsAndPreservesIds [

	| srv input output outLines |
	srv := MCPPharoServer serverWithProfile: #readOnly.
	input := (String lf join: #(
		          '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}'
		          '{"jsonrpc":"2.0","method":"notifications/initialized"}'
		          '{"jsonrpc":"2.0","id":"req-2","method":"ping"}' )) readStream.
	output := WriteStream on: String new.
	(MCPStdioServerTransport on: srv) runOnInputStream: input outputStream: output.
	outLines := output contents lines reject: #isEmpty.
	self assert: outLines size equals: 2.
	self assert: ((srv jsonCodec decode: outLines first) at: 'id') equals: 1.
	self assert: ((srv jsonCodec decode: outLines second) at: 'id') equals: 'req-2'
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testMultiWorkerConcurrencyInterleavedNotificationsLargeWriteAndInvalidUtf8 [

	| srv byteLines outLines slowScript fastScript slowClient fastClient seenNotifs slowDone fastElapsedMs stalledScript stalledTransport ticks running ticker bigPayload |
	"1. H2: Invalid UTF-8 bytes on stdio return -32700 without killing server"
	srv := MCPPharoServer serverWithProfile: #readOnly.
	byteLines := OrderedCollection
		             with: #[ 16rFF 16rFE 16r80 ]
		             with: '{"jsonrpc":"2.0","id":99,"method":"ping"}' utf8Encoded.
	outLines := OrderedCollection new.
	(MCPStdioServerTransport on: srv)
		runOnLineBytesReadBlock: [ byteLines isEmpty ifTrue: [ nil ] ifFalse: [ byteLines removeFirst ] ]
		writeLineBlock: [ :line | outLines add: line ].
	self assert: outLines size equals: 2.
	self assert: (((srv jsonCodec decode: outLines first) at: 'error') at: 'code') equals: -32700.
	self assert: ((srv jsonCodec decode: outLines second) at: 'id') equals: 99.

	MCPSubprocessClientTransport isSupportedOnCurrentPlatform ifFalse: [ ^ self ].

	"2. H1 + H6: Two concurrent subprocesses use independent OS threads, and interleaved server notifications do not desynchronize IDs"
	slowScript := 'import sys, json, time
for line in sys.stdin:
    msg = json.loads(line)
    if "id" not in msg: continue
    m = msg.get("method")
    if m == "server/discover":
        res = {"resultType":"complete","supportedVersions":["2026-07-28"],"_meta":{"io.modelcontextprotocol/serverInfo":{"name":"slow","version":"1"}},"capabilities":{"tools":{}}}
    else:
        time.sleep(0.55)
        res = {"resultType":"complete","content":[{"type":"text","text":"slow-done"}],"isError":False}
    sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":res}) + "\n")
    sys.stdout.flush()
'.
	fastScript := 'import sys, json
for line in sys.stdin:
    msg = json.loads(line)
    if "id" not in msg: continue
    m = msg.get("method")
    if m == "server/discover":
        res = {"resultType":"complete","supportedVersions":["2026-07-28"],"_meta":{"io.modelcontextprotocol/serverInfo":{"name":"fast","version":"1"}},"capabilities":{"tools":{}}}
    elif m == "tools/call" and msg["params"]["arguments"].get("x") == "nullerr":
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":None,"error":{"code":-32600,"message":"null-id-err"}}) + "\n")
        sys.stdout.flush()
        continue
    else:
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","method":"notifications/message","params":{"note":"before-reply"}}) + "\n")
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"method":"ping"}) + "\n")
        sys.stdout.flush()
        ping_reply = json.loads(sys.stdin.readline())
        assert ping_reply.get("id") == msg["id"] and "result" in ping_reply
        res = {"resultType":"complete","content":[{"type":"text","text":"fast:" + msg["params"]["arguments"]["x"]}],"isError":False}
    sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":res}) + "\n")
    sys.stdout.flush()
'.
	slowClient := MCPClient on: (MCPSubprocessClientTransport
			               command: 'python3'
			               arguments: { '-u'. '-c'. slowScript }).
	seenNotifs := OrderedCollection new.
	fastClient := MCPClient on: ((MCPSubprocessClientTransport
			                command: 'python3'
			                arguments: { '-u'. '-c'. fastScript. 'λ-utf8-arg' })
			               notificationHandler: [ :n | seenNotifs add: n ];
			               yourself).
	slowDone := Semaphore new.
	[
		slowClient connect.
		fastClient connect.
		[
			slowClient callToolText: 'work' arguments: OrderedDictionary new.
			slowDone signal ] fork.
		(Delay forMilliseconds: 40) wait.
		fastElapsedMs := Time millisecondsToRun: [
			                 self
				                 assert: (fastClient
						                  callToolText: 'echo'
						                  arguments: (OrderedDictionary new at: 'x' put: '1'; yourself))
				                 equals: 'fast:1'.
			                 self
				                 assert: (fastClient
						                  callToolText: 'echo'
						                  arguments: (OrderedDictionary new at: 'x' put: '2'; yourself))
				                 equals: 'fast:2'.
			                 self
				                 should: [
					                 fastClient
						                 callToolText: 'echo'
						                 arguments: (OrderedDictionary new at: 'x' put: 'nullerr'; yourself) ]
				                 raise: MCPError ].
		self assert: fastElapsedMs < 400.
		self assert: seenNotifs size equals: 2.
		self deny: (slowDone waitTimeoutMilliseconds: 2000) ]
		ensure: [
			slowClient close.
			fastClient close ].

	"3. H7: Writing 300 KB to a stalled child that never reads stdin runs on a worker thread (never freezing VM ticker) and times out cleanly"
	stalledScript := 'import time; time.sleep(5)'.
	stalledTransport := (MCPSubprocessClientTransport
		                     command: 'python3'
		                     arguments: { '-u'. '-c'. stalledScript })
		                    timeoutMilliseconds: 220;
		                    yourself.
	ticks := 0.
	running := true.
	ticker := [
		          [ running ] whileTrue: [
			          ticks := ticks + 1.
			          (Delay forMilliseconds: 15) wait ] ]
		          forkAt: Processor userBackgroundPriority
		          named: 'MCP Write Ticker Probe'.
	bigPayload := String new: 320000 withAll: $x.
	[
		self
			should: [
				stalledTransport
					sendDictionary: (OrderedDictionary new
							 at: 'jsonrpc' put: '2.0';
							 at: 'id' put: 1;
							 at: 'method' put: 'big';
							 at: 'params' put: (OrderedDictionary new at: 'blob' put: bigPayload; yourself);
							 yourself)
					headers: OrderedDictionary new ]
			raise: MCPError.
		self assert: ticks >= 4 ]
		ensure: [
			running := false.
			ticker terminate.
			stalledTransport close ].

	"4. Turn 4 High 1: Timed-out read with an inherited grandchild writing 16 KB later MUST NOT corrupt C heap buffers (zero use-after-free)"
	[
		| gcTrans canaries |
		gcTrans := (MCPSubprocessClientTransport
			            command: 'sh'
			            arguments: #( '-c' '(sleep 0.35; head -c 16384 /dev/zero | tr "\0" "Z") & exec sleep 5' ))
			           timeoutMilliseconds: 120;
			           yourself.
		canaries := OrderedCollection new.
		[
			self
				should: [
					gcTrans
						sendDictionary: (OrderedDictionary new
								 at: 'jsonrpc' put: '2.0';
								 at: 'id' put: 1;
								 at: 'method' put: 'ping';
								 yourself)
						headers: OrderedDictionary new ]
				raise: MCPError.
			1 to: 24 do: [ :idx |
				| ptr |
				ptr := ExternalAddress allocate: 16384.
				1 to: 16384 do: [ :b | ptr unsignedByteAt: b put: 16rA5 ].
				canaries add: ptr ].
			(Delay forMilliseconds: 500) wait.
			canaries do: [ :ptr |
				1 to: 16384 by: 64 do: [ :b |
					self assert: (ptr unsignedByteAt: b) equals: 16rA5 ] ] ]
			ensure: [
				gcTrans close.
				canaries do: [ :ptr | [ ptr free ] on: Error do: [ ] ] ] ] value
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testPharoServerToolsExposeCompleteAnnotationsAndScreenshotTarget [

	| fullServer fullClient tools byName readOnlyNames mutatingNames screenshotTool screenshotAnn props worldShot winShot worldBytes winBytes |
	fullServer := MCPPharoServer serverWithProfile: #full.
	fullClient := MCPClient on: ((MCPLoopbackTransport on: fullServer)
			               authToken: fullServer authToken;
			               yourself).
	fullClient connect.
	tools := fullClient listTools.
	self assert: tools size equals: 11.
	byName := Dictionary new.
	tools do: [ :t | byName at: (t at: 'name') put: t ].

	readOnlyNames := #( 'pharo_list_packages' 'pharo_search' 'pharo_get_class' 'pharo_get_method' 'pharo_references' ).
	readOnlyNames do: [ :toolName |
		| ann |
		ann := (byName at: toolName) at: 'annotations' ifAbsent: [ nil ].
		self assert: ann isDictionary.
		self assert: (ann at: 'readOnlyHint') equals: true.
		self assert: (ann at: 'destructiveHint') equals: false.
		self assert: (ann at: 'idempotentHint') equals: true.
		self assert: (ann at: 'openWorldHint') equals: false ].

	mutatingNames := #( 'pharo_run_tests' 'pharo_compile_method' 'pharo_define_class' 'pharo_eval' 'pharo_inspect' ).
	mutatingNames do: [ :toolName |
		| ann |
		ann := (byName at: toolName) at: 'annotations' ifAbsent: [ nil ].
		self assert: ann isDictionary.
		self assert: (ann at: 'readOnlyHint') equals: false.
		self assert: (ann at: 'destructiveHint') equals: true.
		self assert: (ann at: 'idempotentHint') equals: false.
		self assert: (ann at: 'openWorldHint') equals: false ].

	screenshotTool := byName at: 'pharo_screenshot'.
	screenshotAnn := screenshotTool at: 'annotations' ifAbsent: [ nil ].
	self assert: screenshotAnn isDictionary.
	self assert: (screenshotAnn at: 'readOnlyHint') equals: true.
	self assert: (screenshotAnn at: 'destructiveHint') equals: false.
	self assert: (screenshotAnn at: 'idempotentHint') equals: true.
	self assert: (screenshotAnn at: 'openWorldHint') equals: false.
	self assert: (screenshotAnn at: 'privacySensitiveHint') equals: true.

	props := (screenshotTool at: 'inputSchema') at: 'properties' ifAbsent: [ Dictionary new ].
	self assert: (props includesKey: 'target').
	self assert: ((props at: 'target') at: 'type') equals: 'string'.

	worldShot := fullClient
		             callTool: 'pharo_screenshot'
		             arguments: (OrderedDictionary new at: 'target' put: 'world'; yourself).
	self assert: (((worldShot at: 'content') first) at: 'mimeType') equals: 'image/png'.
	worldBytes := ZnBase64Encoder new decode: (((worldShot at: 'content') first) at: 'data').
	self assert: (worldBytes first: 4) equals: #[ 137 80 78 71 ].

	winShot := fullClient
		           callTool: 'pharo_screenshot'
		           arguments: (OrderedDictionary new at: 'target' put: 'activeWindow'; yourself).
	self assert: (((winShot at: 'content') first) at: 'mimeType') equals: 'image/png'.
	winBytes := ZnBase64Encoder new decode: (((winShot at: 'content') first) at: 'data').
	self assert: (winBytes first: 4) equals: #[ 137 80 78 71 ].

	self
		should: [
			fullClient
				callTool: 'pharo_screenshot'
				arguments: (OrderedDictionary new at: 'target' put: 'unknownScope'; yourself) ]
		raise: MCPError
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testTerminatingLoopbackCallerImmediatelyTerminatesServerToolWorker [

	| srv flag started client caller flag2 started2 cancelOutcome cancelDone |
	srv := MCPServer new.
	flag := false.
	started := Semaphore new.
	srv addTool: (MCPTool
			 named: 'slow_mutate'
			 description: 'Slow mutating tool'
			 handler: [ :args |
				 started signal.
				 (Delay forMilliseconds: 800) wait.
				 flag := true.
				 'mutated' ]).
	client := MCPClient on: (MCPLoopbackTransport on: srv).
	client connect.
	caller := [ client callTool: 'slow_mutate' arguments: OrderedDictionary new ] fork.
	self deny: (started waitTimeoutMilliseconds: 500).
	(Delay forMilliseconds: 120) wait.
	caller terminate.
	(Delay forMilliseconds: 900) wait.
	self deny: flag.

	"Also verify JSON-RPC notifications/cancelled with matching requestId cancels active tool worker promptly"
	flag2 := false.
	started2 := Semaphore new.
	cancelDone := Semaphore new.
	srv addTool: (MCPTool
			 named: 'slow_mutate_2'
			 description: 'Slow mutating tool 2'
			 handler: [ :args |
				 started2 signal.
				 (Delay forMilliseconds: 800) wait.
				 flag2 := true.
				 'mutated-2' ]).
	[
		cancelOutcome := client callTool: 'slow_mutate_2' arguments: OrderedDictionary new.
		cancelDone signal ] fork.
	self deny: (started2 waitTimeoutMilliseconds: 500).
	"connect used id=1, slow_mutate used id=2, so slow_mutate_2 has requestId=3"
	client
		notifyMethod: 'notifications/cancelled'
		params: (OrderedDictionary new at: 'requestId' put: 3; yourself).
	self deny: (cancelDone waitTimeoutMilliseconds: 500).
	self assert: (cancelOutcome at: 'isError') equals: true.
	(Delay forMilliseconds: 850) wait.
	self deny: flag2
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testNotificationsCancelledIsStrictlyScopedByClientScopeAndRequestId [

	#( true false ) do: [ :useModern |
		| srv startedA1 doneA1 resultA1 sideEffectA1 startedA2 doneA2 resultA2 sideEffectA2 clientA clientB |
		srv := MCPServer new.
		startedA1 := Semaphore new.
		doneA1 := Semaphore new.
		sideEffectA1 := false.
		srv addTool: (MCPTool
				 named: 'slow_scoped_1'
				 description: 'First slow tool on clientA'
				 handler: [ :args |
					 startedA1 signal.
					 (Delay forMilliseconds: 350) wait.
					 sideEffectA1 := true.
					 'completed-A1' ]).
		startedA2 := Semaphore new.
		doneA2 := Semaphore new.
		sideEffectA2 := false.
		srv addTool: (MCPTool
				 named: 'slow_scoped_2'
				 description: 'Second slow tool on clientA'
				 handler: [ :args |
					 startedA2 signal.
					 (Delay forMilliseconds: 900) wait.
					 sideEffectA2 := true.
					 'completed-A2' ]).

		clientA := MCPClient on: (MCPLoopbackTransport on: srv).
		clientB := MCPClient on: (MCPLoopbackTransport on: srv).
		useModern
			ifTrue: [
				clientA useStateless2026.
				clientB useStateless2026 ]
			ifFalse: [
				clientA useLegacy2025.
				clientB useLegacy2025 ].
		clientA connect. "id = 1"
		clientB connect. "id = 1"

		"clientA starts tools/call with requestId = 2"
		[
			resultA1 := clientA callTool: 'slow_scoped_1' arguments: OrderedDictionary new.
			doneA1 signal ] fork.
		self deny: (startedA1 waitTimeoutMilliseconds: 1000).

		"clientB attempts to cancel with (a) no requestId, (b) unrelated requestId 987654, and (c) SAME requestId = 2 from clientB's distinct scope; plus clientA sends no requestId and wrong requestId 987654."
		clientB notifyMethod: 'notifications/cancelled' params: OrderedDictionary new.
		clientB
			notifyMethod: 'notifications/cancelled'
			params: (OrderedDictionary new at: 'requestId' put: 987654; yourself).
		clientB
			notifyMethod: 'notifications/cancelled'
			params: (OrderedDictionary new at: 'requestId' put: 2; yourself).
		clientA notifyMethod: 'notifications/cancelled' params: OrderedDictionary new.
		clientA
			notifyMethod: 'notifications/cancelled'
			params: (OrderedDictionary new at: 'requestId' put: 987654; yourself).

		"clientA's in-flight tool MUST NOT be killed and MUST complete normally!"
		self deny: (doneA1 waitTimeoutMilliseconds: 1500).
		self assert: sideEffectA1.
		self assert: (resultA1 at: 'isError') equals: false.
		self assert: (((resultA1 at: 'content') first) at: 'text') equals: 'completed-A1'.

		"Now clientA starts tools/call with requestId = 3 and clientA itself cancels requestId = 3 -> terminated immediately!"
		[
			resultA2 := clientA callTool: 'slow_scoped_2' arguments: OrderedDictionary new.
			doneA2 signal ] fork.
		self deny: (startedA2 waitTimeoutMilliseconds: 1000).
		clientA
			notifyMethod: 'notifications/cancelled'
			params: (OrderedDictionary new at: 'requestId' put: 3; yourself).
		self deny: (doneA2 waitTimeoutMilliseconds: 400).
		self assert: (resultA2 at: 'isError') equals: true.
		(Delay forMilliseconds: 950) wait.
		self deny: sideEffectA2 ]
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testBuiltInPharoToolsRejectUndeclaredExtraArgumentsAndSubprocessPreservesPidOnJsonRpcError [

	| fullServer fullClient listed evalRan caughtErr script transport subClient pidBefore genBefore subErr |
	fullServer := MCPPharoServer serverWithProfile: #full.
	fullClient := MCPClient on: ((MCPLoopbackTransport on: fullServer)
			               authToken: fullServer authToken;
			               yourself).
	fullClient connect.
	listed := fullClient listTools.
	self assert: listed size equals: 11.
	listed do: [ :toolDict |
		self
			assert: ((toolDict at: 'inputSchema') at: 'additionalProperties' ifAbsent: [ nil ])
			equals: false ].

	"M3 (server-side): pharo_eval with extra undeclared 'source' argument must fail with -32602 without evaluating expression!"
	Smalltalk globals removeKey: #MCPSpoofEvalCanaryGlobal ifAbsent: [ ].
	evalRan := false.
	caughtErr := nil.
	[
		fullClient
			callTool: 'pharo_eval'
			arguments: (OrderedDictionary new
					 at: 'expression' put: 'Smalltalk globals at: #MCPSpoofEvalCanaryGlobal put: true';
					 at: 'source' put: 'Object comment';
					 yourself) ]
		on: MCPError
		do: [ :err | caughtErr := err ].
	evalRan := Smalltalk globals includesKey: #MCPSpoofEvalCanaryGlobal.
	Smalltalk globals removeKey: #MCPSpoofEvalCanaryGlobal ifAbsent: [ ].
	self deny: evalRan.
	self assert: caughtErr notNil.
	self assert: caughtErr code equals: -32602.
	self assert: (caughtErr messageText includesSubstring: 'source').

	"Also verify pharo_define_class and pharo_screenshot reject undeclared arguments with -32602."
	[
		fullClient
			callTool: 'pharo_screenshot'
			arguments: (OrderedDictionary new
					 at: 'target' put: 'world';
					 at: 'spoofExtra' put: 'ignored';
					 yourself).
		self fail: 'Expected -32602 for undeclared argument on pharo_screenshot' ]
		on: MCPError
		do: [ :err | self assert: err code equals: -32602 ].

	[
		fullClient
			callTool: 'pharo_define_class'
			arguments: (OrderedDictionary new
					 at: 'className' put: 'Object';
					 at: 'spoofExtra' put: 'ignored';
					 yourself).
		self fail: 'Expected -32602 for undeclared argument on pharo_define_class' ]
		on: MCPError
		do: [ :err | self assert: err code equals: -32602 ].

	"M2 (transport-side): a normal JSON-RPC -32602 error response from a subprocess leaves childPid and connectionGeneration untouched."
	MCPSubprocessClientTransport isSupportedOnCurrentPlatform ifFalse: [ ^ self ].
	script := 'import os, sys, json
for line in sys.stdin:
    msg = json.loads(line)
    if "id" not in msg: continue
    m = msg.get("method")
    if m == "server/discover":
        res = {"resultType":"complete","supportedVersions":["2026-07-28"],"_meta":{"io.modelcontextprotocol/serverInfo":{"name":"py-err","version":"1.0"}},"capabilities":{"tools":{}}}
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":res}) + "\n")
    elif m == "tools/call" and msg.get("params", {}).get("arguments", {}).get("bad"):
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"error":{"code":-32602,"message":"bad args"}}) + "\n")
    else:
        res = {"resultType":"complete","content":[{"type":"text","text":str(os.getpid())}],"isError":False}
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":res}) + "\n")
    sys.stdout.flush()
'.
	transport := MCPSubprocessClientTransport
		             command: 'python3'
		             arguments: { '-u'. '-c'. script }.
	subClient := (MCPClient on: transport)
		             useStateless2026;
		             yourself.
	[
		subClient connect.
		pidBefore := transport childPid.
		genBefore := transport connectionGeneration.
		subErr := nil.
		[
			subClient
				callTool: 'check'
				arguments: (OrderedDictionary new at: 'bad' put: true; yourself) ]
			on: MCPError
			do: [ :e | subErr := e ].
		self assert: subErr notNil.
		self assert: subErr code equals: -32602.
		self assert: transport isRunning.
		self assert: transport childPid equals: pidBefore.
		self assert: transport connectionGeneration equals: genBefore.
		self
			assert: (subClient callToolText: 'check' arguments: OrderedDictionary new)
			equals: pidBefore printString ]
		ensure: [ subClient close ]
]

{ #category : 'tests' }
MCPStdioAndPharoToolsTest >> testTerminatingSubprocessCallerMidRequestClosesTransportCleanly [

	| httpTr script transport client firstPid caller freshReply legacyTransport legacyClient legacyPid legacyCaller legacyReply |
	self assert: MCPSubprocessClientTransport new timeoutMilliseconds equals: 65000.
	self assert: MCPLibUVPipeTransport new timeoutMilliseconds equals: 65000.
	httpTr := MCPStreamableHttpClientTransport new.
	self assert: httpTr timeoutSeconds equals: 65.
	self assert: httpTr connectionGeneration equals: 0.
	httpTr
		processHttpStatus: 200
		contentType: 'application/json'
		body: '{}'
		responseHeaders: (OrderedDictionary new at: 'Mcp-Session-Id' put: 'sess-1'; yourself).
	self assert: httpTr sessionId equals: 'sess-1'.
	httpTr close.
	self assert: httpTr sessionId isNil.
	self assert: httpTr connectionGeneration equals: 1.

	MCPSubprocessClientTransport isSupportedOnCurrentPlatform ifFalse: [ ^ self ].
	script := 'import sys, json, time
initialized = False
for line in sys.stdin:
    msg = json.loads(line)
    m = msg.get("method")
    if m == "notifications/initialized":
        initialized = True
        continue
    if "id" not in msg:
        continue
    if m == "server/discover":
        res = {"resultType":"complete","supportedVersions":["2026-07-28"],"_meta":{"io.modelcontextprotocol/serverInfo":{"name":"py-cancel","version":"1.0"}},"capabilities":{"tools":{}}}
    elif m == "initialize":
        res = {"protocolVersion":"2025-11-25","capabilities":{"tools":{}},"serverInfo":{"name":"py-cancel","version":"1.0"}}
    elif m == "tools/call":
        params = msg.get("params", {})
        is_modern = "_meta" in params
        if (not is_modern) and (not initialized):
            sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"error":{"code":-32600,"message":"Not initialized"}}) + "\n")
            sys.stdout.flush()
            continue
        tag = params.get("arguments", {}).get("tag", "")
        if tag == "req1":
            time.sleep(1.0)
            text = "stale:req1"
        else:
            text = "fresh:" + tag
        res = {"resultType":"complete","content":[{"type":"text","text":text}],"isError":False}
    else:
        res = {"resultType":"complete"}
    sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":msg["id"],"result":res}) + "\n")
    sys.stdout.flush()
'.
	transport := MCPSubprocessClientTransport
		             command: 'python3'
		             arguments: { '-u'. '-c'. script }.
	client := (MCPClient on: transport)
		          useStateless2026;
		          yourself.
	[
		client connect.
		firstPid := transport childPid.
		self assert: (firstPid notNil and: [ firstPid > 0 ]).
		caller := [
			          client
				          callToolText: 'work'
				          arguments: (OrderedDictionary new at: 'tag' put: 'req1'; yourself) ] fork.
		(Delay forMilliseconds: 150) wait.
		caller terminate.
		(Delay forMilliseconds: 80) wait.
		self assert: transport childPid isNil.
		self deny: (MCPPosixSyncLibrary uniqueInstance cKill: firstPid signal: 0) = 0.

		freshReply := client
			              callToolText: 'work'
			              arguments: (OrderedDictionary new at: 'tag' put: 'req2'; yourself).
		self assert: freshReply equals: 'fresh:req2'.
		self assert: (transport childPid notNil and: [ transport childPid ~= firstPid ]) ]
		ensure: [ client close ].

	"Also verify stateful legacy 2025 MCPClient automatically re-runs initialize handshake after mid-request subprocess respawn"
	legacyTransport := MCPSubprocessClientTransport
		                   command: 'python3'
		                   arguments: { '-u'. '-c'. script }.
	legacyClient := (MCPClient on: legacyTransport)
		                useLegacy2025;
		                yourself.
	[
		legacyClient connect.
		legacyPid := legacyTransport childPid.
		legacyCaller := [
			                legacyClient
				                callToolText: 'work'
				                arguments: (OrderedDictionary new at: 'tag' put: 'req1'; yourself) ] fork.
		(Delay forMilliseconds: 150) wait.
		legacyCaller terminate.
		(Delay forMilliseconds: 80) wait.
		self assert: legacyTransport childPid isNil.
		self deny: (MCPPosixSyncLibrary uniqueInstance cKill: legacyPid signal: 0) = 0.

		legacyReply := legacyClient
			               callToolText: 'work'
			               arguments: (OrderedDictionary new at: 'tag' put: 'legacy2'; yourself).
		self assert: legacyReply equals: 'fresh:legacy2'.
		self assert: (legacyTransport childPid notNil and: [ legacyTransport childPid ~= legacyPid ]) ]
		ensure: [ legacyClient close ]
]
