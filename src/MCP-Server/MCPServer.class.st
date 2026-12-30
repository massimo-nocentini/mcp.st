"
I am a pure-Smalltalk Model Context Protocol (MCP) server supporting both legacy stateful revisions (`2025-03-26`..`2025-11-25`) and the modern stateless revision (`2026-07-28`) behind one unified dispatcher.

Security & Concurrency Design:
- `capabilityProfile` defaults to `#readOnly` (`#readOnly` < `#development` < `#full`).
- Over HTTP, `#development` and `#full` require a non-empty `authToken` (`Authorization: Bearer <token>`, auto-generated if not explicitly set) unless `requireAuthForElevatedProfiles: false` is explicitly opted into for isolated local tests.
- Tool execution runs in a bounded worker `Process` at `Processor userSchedulingPriority` (never starving Zinc I/O priority 60 or UI) with `Error , Halt` isolation (never crashing headless Pharo VMs) and watchdog timeout termination, or marshals onto the UI thread (`UIManager default defer:`) when `tool requiresUIThread` is true.
"
Class {
	#name : 'MCPServer',
	#superclass : 'Object',
	#instVars : [
		'serverName',
		'serverVersion',
		'instructions',
		'capabilityProfile',
		'authToken',
		'requireAuthForElevatedProfiles',
		'requireKnownLegacySessions',
		'defaultCacheTtlMs',
		'tools',
		'resources',
		'resourceTemplates',
		'prompts',
		'subscriptionsEnabled',
		'sessions',
		'deletedSessions',
		'sessionTtlSeconds',
		'trafficLog',
		'maxTrafficLogEntries',
		'backgroundErrors',
		'mutex',
		'activeWorkersMutex',
		'activeWorkers',
		'jsonCodec',
		'legacyProtocol',
		'modernProtocol'
	],
	#category : 'MCP-Server-Core',
	#package : 'MCP-Server',
	#tag : 'Core'
}

{ #category : 'profiles' }
MCPServer class >> rankForProfile: aProfileSymbol [

	aProfileSymbol == #readOnly ifTrue: [ ^ 1 ].
	aProfileSymbol == #development ifTrue: [ ^ 2 ].
	aProfileSymbol == #full ifTrue: [ ^ 3 ].
	MCPError signalInvalidParams: 'Unknown capability profile: ' , aProfileSymbol printString
]

{ #category : 'private' }
MCPServer >> activeWorkersDo: aOneArgBlock [

	activeWorkersMutex ifNil: [ activeWorkersMutex := Mutex new ].
	^ activeWorkersMutex critical: [
		  activeWorkers ifNil: [ activeWorkers := IdentitySet new ].
		  aOneArgBlock value: activeWorkers ]
]

{ #category : 'registration' }
MCPServer >> addPrompt: anMCPPrompt [

	mutex critical: [ prompts at: anMCPPrompt name put: anMCPPrompt ].
	^ anMCPPrompt
]

{ #category : 'registration' }
MCPServer >> addResource: anMCPResource [

	mutex critical: [ resources at: anMCPResource uri put: anMCPResource ].
	^ anMCPResource
]

{ #category : 'registration' }
MCPServer >> addResourceTemplate: anMCPResourceTemplate [

	mutex critical: [ resourceTemplates add: anMCPResourceTemplate ].
	^ anMCPResourceTemplate
]

{ #category : 'registration' }
MCPServer >> addTool: anMCPTool [

	mutex critical: [ tools at: anMCPTool name put: anMCPTool ].
	^ anMCPTool
]

{ #category : 'accessing' }
MCPServer >> authToken [

	^ authToken
]

{ #category : 'accessing' }
MCPServer >> authToken: aTokenStringOrNil [

	authToken := aTokenStringOrNil
]

{ #category : 'protocol - results' }
MCPServer >> buildPromptsGetResultFor: paramsDict modern: isModern [

	| name args prompt rawResult messages dict |
	name := paramsDict at: 'name' ifAbsent: [
		        MCPError signalInvalidParams: 'prompts/get requires params.name.' ].
	args := paramsDict at: 'arguments' ifAbsent: [ OrderedDictionary new ].
	args ifNil: [ args := OrderedDictionary new ].
	args isDictionary ifFalse: [
		MCPError signalInvalidParams: 'prompts/get arguments must be a JSON object.' ].
	prompt := mutex critical: [
		          prompts at: name asString ifAbsent: [
			          MCPError signalInvalidParams: 'Unknown prompt: ' , name asString ] ].
	rawResult := self
		             executeMetadataBlockSafely: [ prompt handlerBlock cull: args cull: self ]
		             label: 'Prompt ' , prompt name
		             modern: isModern.
	messages := (rawResult isDictionary and: [ rawResult includesKey: 'messages' ])
		            ifTrue: [ rawResult at: 'messages' ]
		            ifFalse: [
			            { (OrderedDictionary new
				             at: 'role' put: 'user';
				             at: 'content' put: (MCPContent text: rawResult asString);
				             yourself) } ].
	dict := OrderedDictionary new.
	isModern ifTrue: [ dict at: 'resultType' put: 'complete' ].
	prompt description ifNotNil: [ :d | dict at: 'description' put: d ].
	dict at: 'messages' put: messages.
	^ dict
]

{ #category : 'protocol - results' }
MCPServer >> buildPromptsListResultModern: isModern [

	| list dict |
	list := mutex critical: [ (prompts values collect: #asMcpDictionary) asArray ].
	dict := OrderedDictionary new.
	isModern ifTrue: [
		dict
			at: 'resultType' put: 'complete';
			at: 'ttlMs' put: defaultCacheTtlMs;
			at: 'cacheScope' put: self cacheScope ].
	dict at: 'prompts' put: list.
	^ dict
]

{ #category : 'protocol - results' }
MCPServer >> buildResourceTemplatesListResultModern: isModern [

	| list dict |
	list := mutex critical: [ (resourceTemplates collect: #asMcpDictionary) asArray ].
	dict := OrderedDictionary new.
	isModern ifTrue: [
		dict
			at: 'resultType' put: 'complete';
			at: 'ttlMs' put: defaultCacheTtlMs;
			at: 'cacheScope' put: self cacheScope ].
	dict at: 'resourceTemplates' put: list.
	^ dict
]

{ #category : 'protocol - results' }
MCPServer >> buildResourcesListResultModern: isModern [

	| list dict |
	list := mutex critical: [ (resources values collect: #asMcpDictionary) asArray ].
	dict := OrderedDictionary new.
	isModern ifTrue: [
		dict
			at: 'resultType' put: 'complete';
			at: 'ttlMs' put: defaultCacheTtlMs;
			at: 'cacheScope' put: self cacheScope ].
	dict at: 'resources' put: list.
	^ dict
]

{ #category : 'protocol - results' }
MCPServer >> buildResourcesReadResultFor: paramsDict modern: isModern [

	| uri direct contentDict templates matched dict |
	uri := paramsDict at: 'uri' ifAbsent: [
		       MCPError signalInvalidParams: 'resources/read requires params.uri.' ].
	uri := uri asString.
	direct := mutex critical: [ resources at: uri ifAbsent: [ nil ] ].
	direct
		ifNotNil: [
			contentDict := self
				               executeMetadataBlockSafely: [ direct readContentDictionary ]
				               label: 'Resource ' , uri
				               modern: isModern ]
		ifNil: [
			templates := mutex critical: [ resourceTemplates asArray ].
			matched := nil.
			templates do: [ :tpl |
				matched ifNil: [
					(tpl matchUri: uri) ifNotNil: [ :bindings |
						matched := tpl -> bindings ] ] ].
			matched ifNil: [
				isModern
					ifTrue: [
						MCPError
							signalCode: -32602
							message: 'Unknown resource URI: ' , uri
							httpStatus: 400 ]
					ifFalse: [ MCPError signalResourceNotFound: uri ] ].
			contentDict := self
				               executeMetadataBlockSafely: [
				               matched key readForUri: uri bindings: matched value ]
				               label: 'ResourceTemplate ' , uri
				               modern: isModern ].
	dict := OrderedDictionary new.
	isModern ifTrue: [
		dict
			at: 'resultType' put: 'complete';
			at: 'ttlMs' put: defaultCacheTtlMs;
			at: 'cacheScope' put: self cacheScope ].
	dict at: 'contents' put: { contentDict }.
	^ dict
]

{ #category : 'protocol - results' }
MCPServer >> buildToolsCallResultFor: paramsDict modern: isModern [

	^ self
		  buildToolsCallResultFor: paramsDict
		  modern: isModern
		  requestId: nil
		  scope: nil
]

{ #category : 'protocol - results' }
MCPServer >> buildToolsCallResultFor: paramsDict modern: isModern requestId: requestIdOrNil scope: scopeOrNil [

	| name args tool outcome dict |
	name := paramsDict at: 'name' ifAbsent: [
		        MCPError signalInvalidParams: 'tools/call requires params.name.' ].
	args := paramsDict at: 'arguments' ifAbsent: [ OrderedDictionary new ].
	args isNil ifTrue: [ args := OrderedDictionary new ].
	args isDictionary ifFalse: [
		MCPError signalInvalidParams: 'tools/call arguments must be a JSON object.' ].
	tool := mutex critical: [ tools at: name asString ifAbsent: [ nil ] ].
	(tool isNil or: [ (self isToolPermitted: tool) not ]) ifTrue: [
		MCPError signalInvalidParams:
			'Tool ''' , name asString , ''' is unknown or not enabled under profile #'
			, capabilityProfile asString , '.' ].
	self validateToolArguments: args againstSchema: tool inputSchema.
	outcome := self
		           executeToolSafely: tool
		           arguments: args
		           requestId: requestIdOrNil
		           scope: scopeOrNil.
	dict := OrderedDictionary new.
	isModern ifTrue: [ dict at: 'resultType' put: 'complete' ].
	outcome keysAndValuesDo: [ :k :v | dict at: k put: v ].
	^ dict
]

{ #category : 'protocol - results' }
MCPServer >> buildToolsListResultModern: isModern [

	| visible dict |
	visible := self visibleTools collect: #asMcpDictionary.
	dict := OrderedDictionary new.
	isModern ifTrue: [
		dict
			at: 'resultType' put: 'complete';
			at: 'ttlMs' put: defaultCacheTtlMs;
			at: 'cacheScope' put: self cacheScope ].
	dict at: 'tools' put: visible asArray.
	^ dict
]

{ #category : 'accessing' }
MCPServer >> cacheScope [

	^ self requiresAuthentication
		  ifTrue: [ 'private' ]
		  ifFalse: [ 'public' ]
]

{ #category : 'execution' }
MCPServer >> cancelActiveToolWorkers [

	| snapshot |
	snapshot := self activeWorkersDo: [ :set |
		            | current |
		            current := set asArray.
		            set removeAll.
		            current ].
	snapshot do: [ :entry |
		| proc doneSem |
		proc := entry isDictionary
			        ifTrue: [ entry at: #process ]
			        ifFalse: [ entry ].
		doneSem := entry isDictionary
			           ifTrue: [ entry at: #doneSemaphore ifAbsent: [ nil ] ]
			           ifFalse: [ nil ].
		[
			proc == Processor activeProcess ifFalse: [ proc terminate ] ]
			on: Error
			do: [ ].
		doneSem ifNotNil: [ [ doneSem signal ] on: Error do: [ ] ] ].
	^ snapshot size
]

{ #category : 'execution' }
MCPServer >> cancelToolWorkerForRequestId: aRequestId scope: aScopeKey [

	| singleMatch proc doneSem |
	(aRequestId isNil or: [ aScopeKey isNil ]) ifTrue: [ ^ false ].
	singleMatch := self activeWorkersDo: [ :set |
		               | found |
		               found := (set select: [ :entry |
			                         entry isDictionary and: [
				                         (entry at: #scope) = aScopeKey and: [
					                         (entry at: #requestId) = aRequestId ] ] ]) asArray.
		               found size = 1
			               ifTrue: [
				               set remove: found first ifAbsent: [ ].
				               found first ]
			               ifFalse: [ nil ] ].
	singleMatch ifNil: [ ^ false ].
	proc := singleMatch at: #process.
	doneSem := singleMatch at: #doneSemaphore ifAbsent: [ nil ].
	[
		proc == Processor activeProcess ifFalse: [ proc terminate ] ]
		on: Error
		do: [ ].
	doneSem ifNotNil: [ [ doneSem signal ] on: Error do: [ ] ].
	^ true
]

{ #category : 'execution' }
MCPServer >> cancelToolWorkersForScope: aScopeKey [

	| matching |
	aScopeKey ifNil: [ ^ 0 ].
	matching := self activeWorkersDo: [ :set |
		            | found |
		            found := (set select: [ :entry |
			                      entry isDictionary and: [
				                      (entry at: #scope) = aScopeKey ] ]) asArray.
		            found do: [ :entry | set remove: entry ifAbsent: [ ] ].
		            found ].
	matching do: [ :entry |
		| proc doneSem |
		proc := entry at: #process.
		doneSem := entry at: #doneSemaphore ifAbsent: [ nil ].
		[
			proc == Processor activeProcess ifFalse: [ proc terminate ] ]
			on: Error
			do: [ ].
		doneSem ifNotNil: [ [ doneSem signal ] on: Error do: [ ] ] ].
	^ matching size
]

{ #category : 'accessing' }
MCPServer >> capabilityProfile [

	^ capabilityProfile
]

{ #category : 'accessing' }
MCPServer >> capabilityProfile: aProfileSymbol [

	self class rankForProfile: aProfileSymbol.
	capabilityProfile := aProfileSymbol.
	self ensureAuthTokenIfRequired
]

{ #category : 'security' }
MCPServer >> constantTimeEquals: stringA to: stringB [

	| bytesA bytesB diff |
	(stringA isString and: [ stringB isString ]) ifFalse: [ ^ false ].
	bytesA := stringA utf8Encoded.
	bytesB := stringB utf8Encoded.
	bytesA size = bytesB size ifFalse: [ ^ false ].
	diff := 0.
	1 to: bytesA size do: [ :i |
		diff := diff bitOr: ((bytesA at: i) bitXor: (bytesB at: i)) ].
	^ diff = 0
]

{ #category : 'accessing' }
MCPServer >> defaultCacheTtlMs [

	^ defaultCacheTtlMs
]

{ #category : 'accessing' }
MCPServer >> defaultCacheTtlMs: anInteger [

	defaultCacheTtlMs := anInteger
]

{ #category : 'sessions' }
MCPServer >> deleteSessionId: aSessionId [

	^ mutex critical: [
		  | removed |
		  removed := (sessions removeKey: aSessionId ifAbsent: [ nil ]) notNil.
		  removed ifTrue: [
			  deletedSessions size >= 1024 ifTrue: [ deletedSessions removeAll ].
			  deletedSessions add: aSessionId ].
		  removed ]
]

{ #category : 'security' }
MCPServer >> ensureAuthTokenIfRequired [

	| envToken urandom |
	self requiresAuthentication ifFalse: [ ^ self ].
	(authToken notNil and: [ authToken notEmpty ]) ifTrue: [ ^ self ].
	envToken := [ OSEnvironment current at: 'PHARO_MCP_TOKEN' ifAbsent: [ nil ] ]
		            on: Error
		            do: [ nil ].
	(envToken notNil and: [ envToken notEmpty ]) ifTrue: [
		authToken := envToken.
		^ self ].
	urandom := '/dev/urandom' asFileReference.
	authToken := [
		             urandom exists
			             ifTrue: [ urandom binaryReadStreamDo: [ :s | (s next: 32) hex ] ]
			             ifFalse: [ nil ] ]
		             on: Error
		             do: [ nil ].
	(authToken isNil or: [ authToken size < 64 ]) ifTrue: [
		authToken := (SHA256 hashMessage:
			              (UUID new asString , ':' , Time microsecondClockValue printString) utf8Encoded)
			             hex ]
]

{ #category : 'execution' }
MCPServer >> executeMetadataBlockSafely: aZeroArgBlock label: aLabelString modern: isModernBoolean [

	| done resultBox errorBox completed worker timedOut |
	done := Semaphore new.
	resultBox := Array new: 1.
	errorBox := Array new: 1.
	completed := false.
	(MCPToolExecutionEnvironment on: self) beActiveDuring: [
		worker := [
			          [
				          [
					          [
						          resultBox at: 1 put: aZeroArgBlock value.
						          completed := true ]
						          on: Warning
						          do: [ :w | w resume ] ]
					          on: Error , Halt
					          do: [ :ex | errorBox at: 1 put: ex ] ]
				          ensure: [ done signal ] ]
			          forkAt: Processor userSchedulingPriority
			          named: 'MCP Handler Worker: ' , aLabelString ].
	[ timedOut := done waitTimeoutMilliseconds: 30000 ]
		ifCurtailed: [
			completed ifFalse: [ [ worker terminate ] on: Error do: [ ] ] ].
	timedOut ifTrue: [
		worker terminate.
		MCPError signalInternalError: aLabelString , ' timed out after 30000 ms.' ].
	(errorBox at: 1) ifNotNil: [ :ex |
		(ex isKindOf: MCPError) ifTrue: [
			(isModernBoolean and: [ ex code = -32002 ]) ifTrue: [
				MCPError
					signalCode: -32602
					message: ex messageText
					httpStatus: 400 ].
			MCPError
				signalCode: ex code
				message: ex messageText
				httpStatus: ex httpStatusCode
				data: ex data ].
		MCPError signalInternalError:
			aLabelString , ' failed: ' , ex class name , ': ' , (ex messageText ifNil: [ '' ]) ].
	completed ifFalse: [
		MCPError signalInternalError: aLabelString , ' terminated unexpectedly.' ].
	^ resultBox at: 1
]

{ #category : 'execution' }
MCPServer >> executeOnUIThread: aTool arguments: argsDict [

	| uiProc done resultBox errorBox completed cancelled timedOut |
	uiProc := [ UIManager default uiProcess ] on: Error do: [ nil ].
	(uiProc isNil or: [
		 uiProc isTerminated or: [ Processor activeProcess == uiProc ] ]) ifTrue: [
		| directOutcome |
		(MCPToolExecutionEnvironment on: self) beActiveDuring: [
			directOutcome := [
				                 [ self normalizeToolReturnValue: (aTool handlerBlock cull: argsDict cull: self) ]
					                 on: Warning
					                 do: [ :w | w resume ] ]
				                 on: Error , Halt
				                 do: [ :ex | self toolFailureOutcomeForException: ex ] ].
		^ directOutcome ].
	done := Semaphore new.
	resultBox := Array new: 1.
	errorBox := Array new: 1.
	completed := false.
	cancelled := false.
	UIManager default defer: [
		cancelled ifFalse: [
			(MCPToolExecutionEnvironment on: self) beActiveDuring: [
				[
					[
						[
							resultBox at: 1 put: (aTool handlerBlock cull: argsDict cull: self).
							completed := true ]
							on: Warning
							do: [ :w | w resume ] ]
						on: Error , Halt
						do: [ :ex | errorBox at: 1 put: ex ] ]
					ensure: [ done signal ] ] ] ].
	[ timedOut := done waitTimeoutMilliseconds: aTool timeoutMilliseconds ]
		ifCurtailed: [ cancelled := true ].
	timedOut ifTrue: [
		cancelled := true.
		^ self toolFailureOutcomeMessage:
			  'UI-thread tool ''' , aTool name , ''' timed out after '
			  , aTool timeoutMilliseconds printString , ' ms.' ].
	(errorBox at: 1) ifNotNil: [ :ex | ^ self toolFailureOutcomeForException: ex ].
	completed ifFalse: [
		^ self toolFailureOutcomeMessage:
			  'UI-thread tool ''' , aTool name , ''' terminated before producing a result.' ].
	^ self normalizeToolReturnValue: (resultBox at: 1)
]

{ #category : 'execution' }
MCPServer >> executeToolSafely: aTool arguments: argsDict [

	^ self
		  executeToolSafely: aTool
		  arguments: argsDict
		  requestId: nil
		  scope: nil
]

{ #category : 'execution' }
MCPServer >> executeToolSafely: aTool arguments: argsDict requestId: requestIdOrNil scope: scopeOrNil [

	| done resultBox errorBox completed worker workerEntry timedOut |
	aTool requiresUIThread ifTrue: [
		^ self executeOnUIThread: aTool arguments: argsDict ].
	done := Semaphore new.
	resultBox := Array new: 1.
	errorBox := Array new: 1.
	completed := false.
	workerEntry := nil.
	(MCPToolExecutionEnvironment on: self) beActiveDuring: [
		worker := [
			          [
				          [
					          [
						          resultBox at: 1 put: (aTool handlerBlock cull: argsDict cull: self).
						          completed := true ]
						          on: Warning
						          do: [ :w | w resume ] ]
					          on: Error , Halt
					          do: [ :ex | errorBox at: 1 put: ex ] ]
				          ensure: [
					          self activeWorkersDo: [ :set | set remove: workerEntry ifAbsent: [ ] ].
					          done signal ] ] newProcess ].
	worker
		priority: Processor userSchedulingPriority;
		name: 'MCP Tool Worker: ' , aTool name.
	workerEntry := IdentityDictionary new
		               at: #process put: worker;
		               at: #requestId put: requestIdOrNil;
		               at: #scope put: scopeOrNil;
		               at: #doneSemaphore put: done;
		               yourself.
	self activeWorkersDo: [ :set | set add: workerEntry ].
	[
		worker resume.
		timedOut := done waitTimeoutMilliseconds: aTool timeoutMilliseconds ]
		ifCurtailed: [
			self activeWorkersDo: [ :set | set remove: workerEntry ifAbsent: [ ] ].
			completed ifFalse: [ [ worker terminate ] on: Error do: [ ] ] ].
	timedOut ifTrue: [
		self activeWorkersDo: [ :set | set remove: workerEntry ifAbsent: [ ] ].
		[ worker terminate ] on: Error do: [ ].
		^ self toolFailureOutcomeMessage:
			  'Tool ''' , aTool name , ''' timed out after '
			  , aTool timeoutMilliseconds printString , ' ms.' ].
	(errorBox at: 1) ifNotNil: [ :ex | ^ self toolFailureOutcomeForException: ex ].
	completed ifFalse: [
		^ self toolFailureOutcomeMessage:
			  'Tool ''' , aTool name , ''' terminated unexpectedly.' ].
	^ self normalizeToolReturnValue: (resultBox at: 1)
]

{ #category : 'dispatching' }
MCPServer >> handleHttpJsonBody: aJsonString headers: aHeadersDictionary [
	"Process an HTTP POST /mcp payload and answer a Dictionary with #status (Integer), #headers (OrderedDictionary), and #body (String or nil)."

	| responseHeaders decoded batchResponses singleOutcome |
	responseHeaders := OrderedDictionary new.
	[
		[
			self verifyHttpAuthorizationIn: aHeadersDictionary.
			decoded := self jsonCodec decode: aJsonString.
			(decoded isCollection and: [ decoded isDictionary not and: [ decoded isString not ] ])
				ifTrue: [
					decoded isEmpty ifTrue: [
						MCPError signalInvalidRequest: 'JSON-RPC batch array must not be empty.' ].
					(self isModernRequestHeaders: aHeadersDictionary payload: decoded first) ifTrue: [
						MCPError signalInvalidRequest:
							'JSON-RPC batch arrays are not permitted in stateless MCP 2026-07-28.' ].
					self validateLegacySessionHeaderIn: aHeadersDictionary.
					batchResponses := OrderedCollection new.
					decoded do: [ :item |
						| itemResp |
						itemResp := self
							            processBatchItemSafely: item
							            headers: aHeadersDictionary
							            responseHeaders: responseHeaders
							            isHttp: true.
						itemResp ifNotNil: [ batchResponses add: itemResp ] ].
					^ batchResponses isEmpty
						  ifTrue: [
							  OrderedDictionary new
								  at: #status put: 202;
								  at: #headers put: responseHeaders;
								  at: #body put: nil;
								  yourself ]
						  ifFalse: [
							  OrderedDictionary new
								  at: #status put: 200;
								  at: #headers put: responseHeaders;
								  at: #body put: (self jsonCodec encode: batchResponses asArray);
								  yourself ] ].
			singleOutcome := self
				                 processSingleObject: decoded
				                 headers: aHeadersDictionary
				                 responseHeaders: responseHeaders
				                 isHttp: true.
			^ singleOutcome
				  ifNil: [
					  OrderedDictionary new
						  at: #status put: 202;
						  at: #headers put: responseHeaders;
						  at: #body put: nil;
						  yourself ]
				  ifNotNil: [
					  OrderedDictionary new
						  at: #status put: 200;
						  at: #headers put: responseHeaders;
						  at: #body put: (self jsonCodec encode: singleOutcome);
						  yourself ] ]
			on: MCPError
			do: [ :mcpErr |
				| reqId errPayload |
				reqId := (decoded isDictionary and: [ decoded includesKey: 'id' ])
					         ifTrue: [
						         | candidateId |
						         candidateId := decoded at: 'id'.
						         (candidateId isString or: [ candidateId isInteger ])
							         ifTrue: [ candidateId ]
							         ifFalse: [ nil ] ]
					         ifFalse: [ nil ].
				errPayload := MCPJsonRpcMessage
					              errorResponseForId: reqId
					              code: mcpErr code
					              message: mcpErr messageText
					              data: mcpErr data.
				^ OrderedDictionary new
					  at: #status put: mcpErr httpStatusCode;
					  at: #headers put: responseHeaders;
					  at: #body put: (self jsonCodec encode: errPayload);
					  yourself ] ]
		on: Error
		do: [ :unexpectedErr |
			| reqId errPayload |
			reqId := (decoded isDictionary and: [ decoded includesKey: 'id' ])
				         ifTrue: [
					         | candidateId |
					         candidateId := decoded at: 'id'.
					         (candidateId isString or: [ candidateId isInteger ])
						         ifTrue: [ candidateId ]
						         ifFalse: [ nil ] ]
				         ifFalse: [ nil ].
			errPayload := MCPJsonRpcMessage
				              errorResponseForId: reqId
				              code: -32603
				              message: 'Internal server error: ' , unexpectedErr class name , ': '
					              , (unexpectedErr messageText ifNil: [ '' ])
				              data: nil.
			^ OrderedDictionary new
				  at: #status put: 500;
				  at: #headers put: responseHeaders;
				  at: #body put: (self jsonCodec encode: errPayload);
				  yourself ]
]

{ #category : 'dispatching' }
MCPServer >> handleStdioLine: aJsonLine [
	"Process one newline-delimited JSON-RPC frame from stdio and answer a single-line JSON String response, or nil for notifications."

	| responseHeaders decoded batchResponses singleOutcome |
	responseHeaders := OrderedDictionary new.
	[
		[
			decoded := self jsonCodec decode: aJsonLine.
			(decoded isCollection and: [ decoded isDictionary not and: [ decoded isString not ] ])
				ifTrue: [
					decoded isEmpty ifTrue: [
						MCPError signalInvalidRequest: 'JSON-RPC batch array must not be empty.' ].
					batchResponses := OrderedCollection new.
					decoded do: [ :item |
						| itemResp |
						itemResp := self
							            processBatchItemSafely: item
							            headers: OrderedDictionary new
							            responseHeaders: responseHeaders
							            isHttp: false.
						itemResp ifNotNil: [ batchResponses add: itemResp ] ].
					^ batchResponses isEmpty
						  ifTrue: [ nil ]
						  ifFalse: [ self jsonCodec encode: batchResponses asArray ] ].
			singleOutcome := self
				                 processSingleObject: decoded
				                 headers: OrderedDictionary new
				                 responseHeaders: responseHeaders
				                 isHttp: false.
			^ singleOutcome ifNotNil: [ self jsonCodec encode: singleOutcome ] ]
			on: MCPError
			do: [ :mcpErr |
				| reqId |
				reqId := (decoded isDictionary and: [ decoded includesKey: 'id' ])
					         ifTrue: [
						         | candidateId |
						         candidateId := decoded at: 'id'.
						         (candidateId isString or: [ candidateId isInteger ])
							         ifTrue: [ candidateId ]
							         ifFalse: [ nil ] ]
					         ifFalse: [ nil ].
				^ self jsonCodec encode: (MCPJsonRpcMessage
						   errorResponseForId: reqId
						   code: mcpErr code
						   message: mcpErr messageText
						   data: mcpErr data) ] ]
		on: Error
		do: [ :unexpectedErr |
			| reqId |
			reqId := (decoded isDictionary and: [ decoded includesKey: 'id' ])
				         ifTrue: [
					         | candidateId |
					         candidateId := decoded at: 'id'.
					         (candidateId isString or: [ candidateId isInteger ])
						         ifTrue: [ candidateId ]
						         ifFalse: [ nil ] ]
				         ifFalse: [ nil ].
			^ self jsonCodec encode: (MCPJsonRpcMessage
					   errorResponseForId: reqId
					   code: -32603
					   message: 'Internal server error: ' , unexpectedErr class name , ': '
						   , (unexpectedErr messageText ifNil: [ '' ])
					   data: nil) ]
]

{ #category : 'dispatching' }
MCPServer >> handleStdioLineBytes: aByteArray [
	"Decode UTF-8 inside the JSON-RPC error boundary so invalid UTF-8 bytes on stdin return a -32700 Parse Error frame instead of terminating the stdio server."

	| decodedLine trimmed |
	decodedLine := [ aByteArray utf8Decoded ]
		               on: Error
		               do: [ :utfErr |
			               ^ self jsonCodec encode: (MCPJsonRpcMessage
					                  errorResponseForId: nil
					                  code: -32700
					                  message: 'Invalid UTF-8 encoding in JSON-RPC frame: '
						                  , (utfErr messageText ifNil: [ utfErr class name ])
					                  data: nil) ].
	trimmed := decodedLine trimBoth.
	trimmed isEmpty ifTrue: [ ^ nil ].
	^ self handleStdioLine: trimmed
]

{ #category : 'capabilities' }
MCPServer >> hasPromptsCapability [

	^ mutex critical: [ prompts notEmpty ]
]

{ #category : 'capabilities' }
MCPServer >> hasResourcesCapability [

	^ mutex critical: [ resources notEmpty or: [ resourceTemplates notEmpty ] ]
]

{ #category : 'capabilities' }
MCPServer >> hasSubscriptionsCapability [

	^ subscriptionsEnabled == true
]

{ #category : 'capabilities' }
MCPServer >> hasToolsCapability [

	^ self visibleTools notEmpty
]

{ #category : 'headers' }
MCPServer >> headerNamed: aHeaderName in: aHeadersDictionary [

	| target |
	aHeadersDictionary ifNil: [ ^ nil ].
	aHeadersDictionary at: aHeaderName ifPresent: [ :v | ^ v ].
	target := aHeaderName asLowercase.
	aHeadersDictionary keysAndValuesDo: [ :k :v |
		k asString asLowercase = target ifTrue: [ ^ v ] ].
	^ nil
]

{ #category : 'initialization' }
MCPServer >> initialize [

	super initialize.
	serverName := 'pharo-mcp-server'.
	serverVersion := '1.0.0'.
	instructions := 'Live Pharo Smalltalk Model Context Protocol server.'.
	capabilityProfile := #readOnly.
	authToken := nil.
	requireAuthForElevatedProfiles := true.
	requireKnownLegacySessions := false.
	defaultCacheTtlMs := 30000.
	tools := OrderedDictionary new.
	resources := OrderedDictionary new.
	resourceTemplates := OrderedCollection new.
	prompts := OrderedDictionary new.
	subscriptionsEnabled := false.
	sessions := Dictionary new.
	deletedSessions := Set new.
	sessionTtlSeconds := 86400.
	trafficLog := OrderedCollection new.
	maxTrafficLogEntries := 200.
	backgroundErrors := OrderedCollection new.
	mutex := Semaphore forMutualExclusion.
	activeWorkersMutex := Mutex new.
	activeWorkers := IdentitySet new.
	legacyProtocol := MCPLegacySessionProtocol on: self.
	modernProtocol := MCPStateless2026Protocol on: self
]

{ #category : 'accessing' }
MCPServer >> instructions [

	^ instructions
]

{ #category : 'accessing' }
MCPServer >> instructions: aString [

	instructions := aString
]

{ #category : 'private' }
MCPServer >> isModernMessage: anMCPJsonRpcMessage headers: aHeadersDictionary [

	| hdrVer hdrMethod |
	anMCPJsonRpcMessage metaProtocolVersion ifNotNil: [ ^ true ].
	(#( 'server/discover' 'subscriptions/listen' ) includes: anMCPJsonRpcMessage method)
		ifTrue: [ ^ true ].
	hdrMethod := self headerNamed: 'Mcp-Method' in: aHeadersDictionary.
	hdrMethod ifNotNil: [ ^ true ].
	hdrVer := self headerNamed: 'MCP-Protocol-Version' in: aHeadersDictionary.
	(hdrVer notNil and: [ hdrVer >= '2026-07-28' ]) ifTrue: [ ^ true ].
	^ false
]

{ #category : 'private' }
MCPServer >> isModernRequestHeaders: aHeadersDictionary payload: firstItem [

	| metaDict |
	(self headerNamed: 'Mcp-Method' in: aHeadersDictionary) ifNotNil: [ ^ true ].
	((self headerNamed: 'MCP-Protocol-Version' in: aHeadersDictionary) ifNil: [ '' ])
		>= '2026-07-28' ifTrue: [ ^ true ].
	(firstItem isDictionary and: [ (firstItem at: 'params' ifAbsent: [ nil ]) isDictionary ])
		ifTrue: [
			metaDict := (firstItem at: 'params') at: '_meta' ifAbsent: [ nil ].
			(metaDict isDictionary and: [
				 metaDict includesKey: 'io.modelcontextprotocol/protocolVersion' ]) ifTrue: [
				^ true ] ].
	^ false
]

{ #category : 'profiles' }
MCPServer >> isToolPermitted: anMCPTool [

	^ (self class rankForProfile: anMCPTool requiredProfile)
	  <= (self class rankForProfile: capabilityProfile)
]

{ #category : 'accessing' }
MCPServer >> jsonCodec [

	^ jsonCodec ifNil: [ jsonCodec := MCPJsonCodec default ]
]

{ #category : 'accessing' }
MCPServer >> jsonCodec: anMCPJsonCodec [

	jsonCodec := anMCPJsonCodec
]

{ #category : 'capabilities' }
MCPServer >> legacyCapabilitiesDictionary [

	| caps |
	caps := OrderedDictionary new.
	self hasToolsCapability ifTrue: [
		caps at: 'tools' put: (OrderedDictionary new at: 'listChanged' put: false; yourself) ].
	self hasResourcesCapability ifTrue: [
		caps
			at: 'resources'
			put: (OrderedDictionary new
					 at: 'subscribe' put: false;
					 at: 'listChanged' put: false;
					 yourself) ].
	self hasPromptsCapability ifTrue: [
		caps at: 'prompts' put: (OrderedDictionary new at: 'listChanged' put: false; yourself) ].
	^ caps
]

{ #category : 'capabilities' }
MCPServer >> modernCapabilitiesDictionary [

	| caps |
	caps := self legacyCapabilitiesDictionary.
	self hasSubscriptionsCapability ifTrue: [
		caps at: 'subscriptions' put: OrderedDictionary new ].
	^ caps
]

{ #category : 'execution' }
MCPServer >> normalizeToolReturnValue: rawValue [

	(rawValue isDictionary and: [ rawValue includesKey: 'content' ]) ifTrue: [
		^ rawValue ].
	(rawValue isDictionary and: [ rawValue includesKey: 'type' ]) ifTrue: [
		^ OrderedDictionary new
			  at: 'content' put: { rawValue };
			  at: 'isError' put: false;
			  yourself ].
	^ OrderedDictionary new
		  at: 'content' put: { (MCPContent text: rawValue asString) };
		  at: 'isError' put: false;
		  yourself
]

{ #category : 'private' }
MCPServer >> processBatchItemSafely: item headers: aHeadersDictionary responseHeaders: responseHeaders isHttp: isHttpBoolean [

	^ [
		  [
			  self
				  processSingleObject: item
				  headers: aHeadersDictionary
				  responseHeaders: responseHeaders
				  isHttp: isHttpBoolean ]
			  on: MCPError
			  do: [ :mcpErr |
				  | reqId |
				  reqId := (item isDictionary and: [ item includesKey: 'id' ])
					           ifTrue: [
						           | cid |
						           cid := item at: 'id'.
						           (cid isString or: [ cid isInteger ])
							           ifTrue: [ cid ]
							           ifFalse: [ nil ] ]
					           ifFalse: [ nil ].
				  MCPJsonRpcMessage
					  errorResponseForId: reqId
					  code: mcpErr code
					  message: mcpErr messageText
					  data: mcpErr data ] ]
		  on: Error
		  do: [ :err |
			  | reqId |
			  reqId := (item isDictionary and: [ item includesKey: 'id' ])
				           ifTrue: [
					           | cid |
					           cid := item at: 'id'.
					           (cid isString or: [ cid isInteger ])
						           ifTrue: [ cid ]
						           ifFalse: [ nil ] ]
				           ifFalse: [ nil ].
			  MCPJsonRpcMessage
				  errorResponseForId: reqId
				  code: -32603
				  message: 'Internal server error: ' , err class name , ': '
					  , (err messageText ifNil: [ '' ])
				  data: nil ]
]

{ #category : 'private' }
MCPServer >> processSingleObject: aDictionary headers: aHeadersDictionary responseHeaders: responseHeaders isHttp: isHttpBoolean [

	| msg protocol result |
	msg := MCPJsonRpcMessage fromDictionary: aDictionary.
	protocol := (self isModernMessage: msg headers: aHeadersDictionary)
		            ifTrue: [ modernProtocol ]
		            ifFalse: [ legacyProtocol ].
	self recordTrafficDirection: #in message: aDictionary.
	(msg isNotification or: [ msg isResponse ]) ifTrue: [
		protocol
			dispatchMessage: msg
			headers: aHeadersDictionary
			responseHeaders: responseHeaders
			isHttp: isHttpBoolean.
		^ nil ].
	[
		result := protocol
			          dispatchMessage: msg
			          headers: aHeadersDictionary
			          responseHeaders: responseHeaders
			          isHttp: isHttpBoolean.
		result := MCPJsonRpcMessage resultResponseForId: msg id result: result ]
		on: MCPError
		do: [ :mcpErr |
			"Over HTTP, pass modern 2026-07-28 errors AND legacy session/version/auth transport errors (-32600 / -32001 with non-200 HTTP status) up so HTTP status codes are preserved, while legacy application errors (-32601/-32602/-32002) keep HTTP 200."
			(isHttpBoolean and: [
				 protocol == modernProtocol or: [
					 mcpErr httpStatusCode ~= 200 and: [
						 mcpErr code = -32600 or: [ mcpErr code = -32001 ] ] ] ]) ifTrue: [
				mcpErr pass ].
			result := MCPJsonRpcMessage
				          errorResponseForId: msg id
				          code: mcpErr code
				          message: mcpErr messageText
				          data: mcpErr data ].
	self recordTrafficDirection: #out message: result.
	^ result
]

{ #category : 'logging' }
MCPServer >> recordBackgroundException: anException [

	mutex critical: [
		backgroundErrors size >= 50 ifTrue: [ backgroundErrors removeFirst ].
		backgroundErrors add: anException class name , ': '
			, (anException messageText ifNil: [ '' ]) ]
]

{ #category : 'logging' }
MCPServer >> recordTrafficDirection: dirSymbol message: aDictionary [

	| sanitized |
	sanitized := self truncateForTrafficLog: aDictionary.
	mutex critical: [
		trafficLog size >= maxTrafficLogEntries ifTrue: [ trafficLog removeFirst ].
		trafficLog add: (OrderedDictionary new
				 at: #timestamp put: DateAndTime now;
				 at: #direction put: dirSymbol;
				 at: #payload put: sanitized;
				 yourself) ]
]

{ #category : 'sessions' }
MCPServer >> registerNewSessionForVersion: aVersionString [

	| urandom sid |
	urandom := '/dev/urandom' asFileReference.
	sid := [
		       urandom exists
			       ifTrue: [ urandom binaryReadStreamDo: [ :s | (s next: 24) hex ] ]
			       ifFalse: [ nil ] ]
		       on: Error
		       do: [ nil ].
	(sid isNil or: [ sid size < 48 ]) ifTrue: [
		sid := (SHA256 hashMessage:
			        (UUID new asString , ':' , Time microsecondClockValue printString) utf8Encoded)
			       hex ].
	mutex critical: [
		deletedSessions remove: sid ifAbsent: [ ].
		sessions at: sid put: (OrderedDictionary new
				 at: #createdAt put: DateAndTime now;
				 at: #protocolVersion put: aVersionString;
				 yourself) ].
	^ sid
]

{ #category : 'accessing' }
MCPServer >> requireAuthForElevatedProfiles [

	^ requireAuthForElevatedProfiles == true
]

{ #category : 'accessing' }
MCPServer >> requireAuthForElevatedProfiles: aBoolean [

	requireAuthForElevatedProfiles := aBoolean == true.
	self ensureAuthTokenIfRequired
]

{ #category : 'accessing' }
MCPServer >> requireKnownLegacySessions [

	^ requireKnownLegacySessions == true
]

{ #category : 'accessing' }
MCPServer >> requireKnownLegacySessions: aBoolean [

	requireKnownLegacySessions := aBoolean == true
]

{ #category : 'headers' }
MCPServer >> resolveClientScopeFromHeaders: aHeadersDictionary isHttp: isHttpBoolean modern: isModernBoolean [

	| sid clientScope authHdr |
	isModernBoolean ifFalse: [
		sid := self headerNamed: 'Mcp-Session-Id' in: aHeadersDictionary.
		(sid notNil and: [ sid notEmpty ]) ifTrue: [ ^ 'session:' , sid ] ].
	clientScope := self headerNamed: 'X-Mcp-Client-Scope' in: aHeadersDictionary.
	(clientScope notNil and: [ clientScope notEmpty ]) ifTrue: [
		^ 'scope:' , clientScope ].
	authHdr := self headerNamed: 'Authorization' in: aHeadersDictionary.
	(authHdr notNil and: [ authHdr notEmpty ]) ifTrue: [ ^ 'auth:' , authHdr ].
	isHttpBoolean ifFalse: [ ^ 'stdio' ].
	^ nil
]

{ #category : 'security' }
MCPServer >> requiresAuthentication [

	(authToken notNil and: [ authToken notEmpty ]) ifTrue: [ ^ true ].
	^ self requireAuthForElevatedProfiles and: [ capabilityProfile ~~ #readOnly ]
]

{ #category : 'accessing' }
MCPServer >> serverInfoDictionary [

	^ OrderedDictionary new
		  at: 'name' put: serverName;
		  at: 'version' put: serverVersion;
		  yourself
]

{ #category : 'accessing' }
MCPServer >> serverName [

	^ serverName
]

{ #category : 'accessing' }
MCPServer >> serverName: aString [

	serverName := aString
]

{ #category : 'accessing' }
MCPServer >> serverVersion [

	^ serverVersion
]

{ #category : 'accessing' }
MCPServer >> serverVersion: aString [

	serverVersion := aString
]

{ #category : 'accessing' }
MCPServer >> subscriptionsEnabled: aBoolean [

	subscriptionsEnabled := aBoolean == true
]

{ #category : 'constants' }
MCPServer >> supportedProtocolVersions [

	^ #( '2026-07-28' '2025-11-25' '2025-06-18' '2025-03-26' )
]

{ #category : 'execution' }
MCPServer >> toolFailureOutcomeForException: anException [

	^ self toolFailureOutcomeMessage:
		  anException class name , ': ' , (anException messageText ifNil: [ '' ])
]

{ #category : 'execution' }
MCPServer >> toolFailureOutcomeMessage: aMessageString [

	^ OrderedDictionary new
		  at: 'content' put: { (MCPContent text: aMessageString) };
		  at: 'isError' put: true;
		  yourself
]

{ #category : 'accessing' }
MCPServer >> trafficLog [

	^ mutex critical: [ trafficLog asArray ]
]

{ #category : 'logging' }
MCPServer >> truncateForTrafficLog: anObject [

	anObject isString ifTrue: [
		^ anObject size > 2048
			  ifTrue: [ (anObject first: 2048) , '...<' , anObject size printString , ' chars>' ]
			  ifFalse: [ anObject ] ].
	anObject isDictionary ifTrue: [
		| out |
		out := OrderedDictionary new.
		anObject keysAndValuesDo: [ :k :v |
			out at: k put: (self truncateForTrafficLog: v) ].
		^ out ].
	(anObject isCollection and: [ (anObject isKindOf: ByteArray) not ]) ifTrue: [
		^ (anObject collect: [ :each | self truncateForTrafficLog: each ]) asArray ].
	^ anObject
]

{ #category : 'sessions' }
MCPServer >> validateLegacySessionHeaderIn: aHeadersDictionary [

	| sid wasDeleted entry isExpired |
	sid := self headerNamed: 'Mcp-Session-Id' in: aHeadersDictionary.
	(sid notNil and: [ sid notEmpty ]) ifTrue: [
		wasDeleted := mutex critical: [ deletedSessions includes: sid ].
		wasDeleted ifTrue: [
			MCPError
				signalCode: -32600
				message: 'Mcp-Session-Id was terminated via DELETE.'
				httpStatus: 404 ] ].
	self requireKnownLegacySessions ifFalse: [ ^ self ].
	(sid isNil or: [ sid isEmpty ]) ifTrue: [
		MCPError
			signalCode: -32600
			message: 'Missing required Mcp-Session-Id header.'
			httpStatus: 400 ].
	entry := mutex critical: [ sessions at: sid ifAbsent: [ nil ] ].
	entry ifNil: [
		MCPError
			signalCode: -32600
			message: 'Unknown or expired Mcp-Session-Id.'
			httpStatus: 404 ].
	isExpired := (DateAndTime now - (entry at: #createdAt)) asSeconds > sessionTtlSeconds.
	isExpired ifTrue: [
		mutex critical: [ sessions removeKey: sid ifAbsent: [ ] ].
		MCPError
			signalCode: -32600
			message: 'Expired Mcp-Session-Id.'
			httpStatus: 404 ]
]

{ #category : 'validation' }
MCPServer >> validateToolArguments: argsDict againstSchema: schemaDict [

	| reqs props addProps |
	(schemaDict isNil or: [ schemaDict isDictionary not ]) ifTrue: [ ^ self ].
	reqs := schemaDict at: 'required' ifAbsent: [ #(  ) ].
	reqs do: [ :reqKey |
		(argsDict includesKey: reqKey asString) ifFalse: [
			MCPError signalInvalidParams:
				'Missing required tool argument: ' , reqKey asString ] ].
	props := schemaDict at: 'properties' ifAbsent: [ OrderedDictionary new ].
	addProps := schemaDict at: 'additionalProperties' ifAbsent: [ true ].
	argsDict keysAndValuesDo: [ :k :val |
		| propSchema expectedType |
		propSchema := props isDictionary
			              ifTrue: [ props at: k asString ifAbsent: [ nil ] ]
			              ifFalse: [ nil ].
		propSchema
			ifNil: [
				(addProps == false and: [ props isDictionary ]) ifTrue: [
					MCPError signalInvalidParams:
						'Unexpected argument ''' , k asString , ''' for tool.' ] ]
			ifNotNil: [
				expectedType := (propSchema at: 'type' ifAbsent: [ nil ]) ifNotNil: [ :t |
					                t isString ifTrue: [ t asLowercase ] ifFalse: [ nil ] ].
				(expectedType = 'string' and: [ val isString not ]) ifTrue: [
					MCPError signalInvalidParams: 'Argument ''' , k asString , ''' must be a String.' ].
				(expectedType = 'integer' and: [ val isInteger not ]) ifTrue: [
					MCPError signalInvalidParams: 'Argument ''' , k asString , ''' must be an Integer.' ].
				(expectedType = 'number' and: [ val isNumber not ]) ifTrue: [
					MCPError signalInvalidParams: 'Argument ''' , k asString , ''' must be a Number.' ].
				(expectedType = 'boolean' and: [ (val == true or: [ val == false ]) not ]) ifTrue: [
					MCPError signalInvalidParams: 'Argument ''' , k asString , ''' must be a Boolean.' ].
				(propSchema at: 'enum' ifAbsent: [ nil ]) ifNotNil: [ :enumValues |
					(enumValues isCollection and: [ (enumValues includes: val) not ]) ifTrue: [
						MCPError signalInvalidParams:
							'Argument ''' , k asString , ''' must be one of '
							, enumValues asArray printString , '.' ] ] ] ]
]

{ #category : 'security' }
MCPServer >> verifyHttpAuthorizationIn: aHeadersDictionary [

	| authHeader prefixLen presented |
	self ensureAuthTokenIfRequired.
	self requiresAuthentication ifFalse: [ ^ self ].
	authHeader := self headerNamed: 'Authorization' in: aHeadersDictionary.
	prefixLen := 'Bearer ' size.
	(authHeader isString and: [
		 authHeader size > prefixLen and: [
			 (authHeader copyFrom: 1 to: prefixLen) asLowercase = 'bearer ' ] ]) ifFalse: [
		MCPError
			signalCode: -32001
			message: 'Missing or invalid Authorization Bearer token.'
			httpStatus: 401 ].
	presented := authHeader allButFirst: prefixLen.
	(self constantTimeEquals: presented to: authToken) ifFalse: [
		MCPError
			signalCode: -32001
			message: 'Unauthorized Bearer token.'
			httpStatus: 401 ]
]

{ #category : 'accessing' }
MCPServer >> visibleTools [

	^ mutex critical: [
		  tools values select: [ :tool | self isToolPermitted: tool ] ]
]
