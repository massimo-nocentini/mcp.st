"
I am a Model Context Protocol client supporting both:
- Modern stateless MCP `2026-07-28` (`useStateless2026`: `server/discover`, `MCP-Protocol-Version` + `Mcp-Method` + `Mcp-Name` headers, and `_meta['io.modelcontextprotocol/protocolVersion']`), and
- Legacy stateful MCP `2025-11-25` / `2025-06-18` / `2025-03-26` (`useLegacy2025`: `initialize` + `notifications/initialized` + `Mcp-Session-Id`).

I work over any `MCPClientTransport` (`MCPLoopbackTransport`, `MCPStreamableHttpClientTransport` via `ZnClient` or WebAssembly `WebFetch`, `MCPSubprocessClientTransport`, or `MCPLibUVPipeTransport`).
"
Class {
	#name : 'MCPClient',
	#superclass : 'Object',
	#instVars : [
		'transport',
		'protocolVersion',
		'clientName',
		'clientVersion',
		'clientCapabilities',
		'nextRequestId',
		'serverInfo',
		'serverCapabilities',
		'supportedServerVersions',
		'connected',
		'connectedGeneration'
	],
	#category : 'MCP-Client',
	#package : 'MCP-Client'
}

{ #category : 'encoding' }
MCPClient class >> encodeMcpNameHeader: aNameString [
	"Encode non-ASCII or control-character tool/resource/prompt names as `=?base64?<b64>?=` for HTTP `Mcp-Name` headers per MCP 2026-07-28."

	| str needsEncoding encoded |
	str := aNameString asString.
	needsEncoding := (str beginsWith: '=?') or: [
		                 str anySatisfy: [ :ch |
			                 | code |
			                 code := ch asciiValue.
			                 code < 33 or: [ code > 126 ] ] ].
	needsEncoding ifFalse: [ ^ str ].
	encoded := (ZnBase64Encoder new encode: str utf8Encoded) reject: [ :ch |
		           ch = Character cr or: [ ch = Character lf ] ].
	^ '=?base64?' , encoded , '?='
]

{ #category : 'instance creation' }
MCPClient class >> on: anMCPClientTransport [

	^ self new
		  transport: anMCPClientTransport;
		  yourself
]

{ #category : 'private' }
MCPClient >> allocateRequestId [

	| id |
	id := nextRequestId.
	nextRequestId := nextRequestId + 1.
	^ id
]

{ #category : 'private' }
MCPClient >> attachProtocolMetaTo: paramsDictionary [

	| out meta |
	out := OrderedDictionary new.
	paramsDictionary ifNotNil: [
		paramsDictionary keysAndValuesDo: [ :k :v | out at: k put: v ] ].
	self isModernStateless ifFalse: [ ^ out ].
	meta := OrderedDictionary new.
	(out at: '_meta' ifAbsent: [ nil ]) ifNotNil: [ :existing |
		existing isDictionary ifTrue: [
			existing keysAndValuesDo: [ :k :v | meta at: k put: v ] ] ].
	meta at: 'io.modelcontextprotocol/protocolVersion' put: protocolVersion.
	(meta includesKey: 'io.modelcontextprotocol/clientCapabilities') ifFalse: [
		meta
			at: 'io.modelcontextprotocol/clientCapabilities'
			put: (clientCapabilities ifNil: [ OrderedDictionary new ]) ].
	out at: '_meta' put: meta.
	^ out
]

{ #category : 'private' }
MCPClient >> buildHeadersForMethod: methodString nameHeader: nameOrNil [

	| headers |
	headers := OrderedDictionary new.
	headers at: 'MCP-Protocol-Version' put: protocolVersion.
	self isModernStateless ifTrue: [
		headers at: 'Mcp-Method' put: methodString.
		nameOrNil ifNotNil: [
			headers at: 'Mcp-Name' put: (self class encodeMcpNameHeader: nameOrNil asString) ] ].
	^ headers
]

{ #category : 'operations' }
MCPClient >> callTool: aToolName arguments: anArgumentsDictionaryOrNil [

	| params |
	params := OrderedDictionary new
		          at: 'name' put: aToolName asString;
		          at: 'arguments' put: (anArgumentsDictionaryOrNil ifNil: [ OrderedDictionary new ]);
		          yourself.
	^ self
		  requestMethod: 'tools/call'
		  params: params
		  nameHeader: aToolName asString
]

{ #category : 'operations' }
MCPClient >> callToolText: aToolName arguments: anArgumentsDictionaryOrNil [
	"Convenience wrapper returning concatenated text blocks and signaling MCPError when `isError` is true."

	| result content text |
	result := self callTool: aToolName arguments: anArgumentsDictionaryOrNil.
	content := result at: 'content' ifAbsent: [ #(  ) ].
	text := String streamContents: [ :s |
		        content withIndexDo: [ :item :idx |
			        (item isDictionary and: [ (item at: 'type' ifAbsent: [ '' ]) = 'text' ]) ifTrue: [
				        idx > 1 ifTrue: [ s lf ].
				        s nextPutAll: (item at: 'text' ifAbsent: [ '' ]) asString ] ] ].
	(result at: 'isError' ifAbsent: [ false ]) == true ifTrue: [
		MCPError signalCode: -32000 message: text ].
	^ text
]

{ #category : 'accessing' }
MCPClient >> clientCapabilities [

	^ clientCapabilities
]

{ #category : 'accessing' }
MCPClient >> clientCapabilities: aDictionary [

	clientCapabilities := aDictionary
]

{ #category : 'lifecycle' }
MCPClient >> close [

	connected := false.
	transport ifNotNil: [ transport close ]
]

{ #category : 'private' }
MCPClient >> collectPaginatedMethod: aMethodString resultKey: aResultKey [

	| all cursor seenCursors params resp page next |
	all := OrderedCollection new.
	cursor := nil.
	seenCursors := Set new.
	[
		params := OrderedDictionary new.
		cursor ifNotNil: [ params at: 'cursor' put: cursor ].
		resp := self
			        requestMethod: aMethodString
			        params: params
			        nameHeader: nil.
		page := resp at: aResultKey ifAbsent: [ #(  ) ].
		all addAll: page.
		next := resp at: 'nextCursor' ifAbsent: [ nil ].
		(next isNil or: [
			 next isString not or: [
				 next isEmpty or: [ seenCursors includes: next ] ] ]) ifTrue: [
			^ all asArray ].
		seenCursors add: next.
		cursor := next ] repeat
]

{ #category : 'lifecycle' }
MCPClient >> connect [

	| resp metaDict |
	self isModernStateless
		ifTrue: [
			resp := self
				        requestMethod: 'server/discover'
				        params: OrderedDictionary new
				        nameHeader: nil.
			metaDict := resp at: '_meta' ifAbsent: [ nil ].
			serverInfo := (metaDict isDictionary and: [
				               metaDict includesKey: 'io.modelcontextprotocol/serverInfo' ])
				              ifTrue: [ metaDict at: 'io.modelcontextprotocol/serverInfo' ]
				              ifFalse: [ resp at: 'serverInfo' ifAbsent: [ OrderedDictionary new ] ].
			supportedServerVersions := resp
				                           at: 'supportedVersions'
				                           ifAbsent: [ resp at: 'protocolVersions' ifAbsent: [ #(  ) ] ].
			serverCapabilities := resp at: 'capabilities' ifAbsent: [ OrderedDictionary new ].
			connected := true.
			connectedGeneration := transport ifNotNil: [ transport connectionGeneration ].
			^ resp ]
		ifFalse: [
			| initParams |
			initParams := OrderedDictionary new
				              at: 'protocolVersion' put: protocolVersion;
				              at: 'capabilities' put: (clientCapabilities ifNil: [ OrderedDictionary new ]);
				              at: 'clientInfo'
				              put: (OrderedDictionary new
						               at: 'name' put: clientName;
						               at: 'version' put: clientVersion;
						               yourself);
				              yourself.
			resp := self
				        requestMethod: 'initialize'
				        params: initParams
				        nameHeader: nil.
			protocolVersion := (resp at: 'protocolVersion' ifAbsent: [ protocolVersion ]) asString.
			serverInfo := resp at: 'serverInfo' ifAbsent: [ OrderedDictionary new ].
			serverCapabilities := resp at: 'capabilities' ifAbsent: [ OrderedDictionary new ].
			self notifyMethod: 'notifications/initialized' params: nil.
			connected := true.
			connectedGeneration := transport ifNotNil: [ transport connectionGeneration ].
			^ resp ]
]

{ #category : 'operations' }
MCPClient >> getPrompt: aPromptName arguments: anArgumentsDictionaryOrNil [

	| params |
	params := OrderedDictionary new
		          at: 'name' put: aPromptName asString;
		          yourself.
	anArgumentsDictionaryOrNil ifNotNil: [
		params at: 'arguments' put: anArgumentsDictionaryOrNil ].
	^ self
		  requestMethod: 'prompts/get'
		  params: params
		  nameHeader: aPromptName asString
]

{ #category : 'initialization' }
MCPClient >> initialize [

	super initialize.
	protocolVersion := '2026-07-28'.
	clientName := 'pharo-mcp-client'.
	clientVersion := '1.0.0'.
	clientCapabilities := OrderedDictionary new.
	nextRequestId := 1.
	connected := false
]

{ #category : 'testing' }
MCPClient >> isConnected [

	^ connected == true
]

{ #category : 'testing' }
MCPClient >> isModernStateless [

	^ protocolVersion >= '2026-07-28'
]

{ #category : 'operations' }
MCPClient >> listPrompts [

	^ self collectPaginatedMethod: 'prompts/list' resultKey: 'prompts'
]

{ #category : 'operations' }
MCPClient >> listResourceTemplates [

	^ self collectPaginatedMethod: 'resources/templates/list' resultKey: 'resourceTemplates'
]

{ #category : 'operations' }
MCPClient >> listResources [

	^ self collectPaginatedMethod: 'resources/list' resultKey: 'resources'
]

{ #category : 'operations' }
MCPClient >> listTools [

	^ self collectPaginatedMethod: 'tools/list' resultKey: 'tools'
]

{ #category : 'private' }
MCPClient >> notifyMethod: aMethodString params: aParamsDictOrNil [

	| payload headers |
	payload := MCPJsonRpcMessage
		           notificationMethod: aMethodString
		           params: aParamsDictOrNil.
	headers := self buildHeadersForMethod: aMethodString nameHeader: nil.
	transport sendDictionary: payload headers: headers
]

{ #category : 'accessing' }
MCPClient >> protocolVersion [

	^ protocolVersion
]

{ #category : 'accessing' }
MCPClient >> protocolVersion: aVersionString [

	protocolVersion := aVersionString asString
]

{ #category : 'operations' }
MCPClient >> readResource: aUriString [

	| params resp |
	params := OrderedDictionary new
		          at: 'uri' put: aUriString asString;
		          yourself.
	resp := self
		        requestMethod: 'resources/read'
		        params: params
		        nameHeader: aUriString asString.
	^ resp at: 'contents' ifAbsent: [ #(  ) ]
]

{ #category : 'private' }
MCPClient >> requestMethod: aMethodString params: aParamsDictionary nameHeader: nameOrNil [

	| reqId preparedParams payload headers decoded msg err |
	(connected == true and: [
		 self isModernStateless not and: [
			 aMethodString ~= 'initialize' and: [
				 connectedGeneration notNil and: [
					 transport notNil and: [
						 transport connectionGeneration ~= connectedGeneration ] ] ] ] ]) ifTrue: [
		connectedGeneration := nil.
		self connect ].
	reqId := self allocateRequestId.
	preparedParams := self attachProtocolMetaTo: aParamsDictionary.
	payload := MCPJsonRpcMessage
		           requestId: reqId
		           method: aMethodString
		           params: preparedParams.
	headers := self buildHeadersForMethod: aMethodString nameHeader: nameOrNil.
	decoded := transport
		           sendRequestDictionary: payload
		           expectedId: reqId
		           headers: headers.
	decoded ifNil: [
		MCPError signalInternalError: 'Transport returned empty response for ' , aMethodString ].
	msg := MCPJsonRpcMessage fromDictionary: decoded.
	msg isResponse ifFalse: [
		MCPError signalInternalError:
			'Expected JSON-RPC response for ' , aMethodString , ', got request/notification.' ].
	(msg id = reqId or: [ msg id isNil and: [ msg isErrorResponse ] ]) ifFalse: [
		MCPError signalInternalError:
			'JSON-RPC response id mismatch: expected ' , reqId printString
			, ' but received ' , msg id printString ].
	msg isErrorResponse ifTrue: [
		err := msg errorObject.
		MCPError
			signalCode: (err at: 'code' ifAbsent: [ -32603 ])
			message: (err at: 'message' ifAbsent: [ 'Remote MCP error' ])
			httpStatus: 200
			data: (err at: 'data' ifAbsent: [ nil ]) ].
	^ msg result
]

{ #category : 'accessing' }
MCPClient >> serverCapabilities [

	^ serverCapabilities
]

{ #category : 'accessing' }
MCPClient >> serverInfo [

	^ serverInfo
]

{ #category : 'accessing' }
MCPClient >> supportedServerVersions [

	^ supportedServerVersions
]

{ #category : 'accessing' }
MCPClient >> transport [

	^ transport
]

{ #category : 'accessing' }
MCPClient >> transport: anMCPClientTransport [

	transport := anMCPClientTransport
]

{ #category : 'configuring' }
MCPClient >> useLegacy2025 [

	protocolVersion := '2025-11-25'
]

{ #category : 'configuring' }
MCPClient >> useStateless2026 [

	protocolVersion := '2026-07-28'
]
