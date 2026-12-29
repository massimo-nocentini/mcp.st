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
	OSPlatform current isWindows ifTrue: [ ^ self skip ].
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

	OSPlatform current isWindows ifTrue: [ ^ self ].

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
