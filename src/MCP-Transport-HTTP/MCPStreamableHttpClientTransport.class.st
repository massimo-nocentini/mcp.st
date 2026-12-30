"
I am a Streamable HTTP client transport for `MCPClient`.
- On WebAssembly VMs with `WebFetchPlugin` (`web-fetch.st`), I automatically select `WebFetch` so browser and Node WebAssembly images can invoke CORS-enabled remote MCP servers.
- On native VMs, I use Pharo's built-in `ZnClient`.
- I handle both `application/json` responses and `text/event-stream` SSE responses, and preserve `Mcp-Session-Id` across stateful 2025 sessions.
"
Class {
	#name : 'MCPStreamableHttpClientTransport',
	#superclass : 'MCPClientTransport',
	#instVars : [
		'endpointUrl',
		'authToken',
		'sessionId',
		'timeoutSeconds',
		'extraHeaders',
		'connectionGeneration',
		'clientScopeId'
	],
	#category : 'MCP-Transport-HTTP',
	#package : 'MCP-Transport-HTTP'
}

{ #category : 'testing' }
MCPStreamableHttpClientTransport class >> isWebFetchPreferred [

	| wfClass status |
	wfClass := Smalltalk globals at: #WebFetch ifAbsent: [ ^ false ].
	status := [ wfClass availability ] on: Error do: [ #unavailable ].
	^ #( #ready #off ) includes: status
]

{ #category : 'instance creation' }
MCPStreamableHttpClientTransport class >> url: aUrlString [

	^ self new
		  endpointUrl: aUrlString;
		  yourself
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> authToken [

	^ authToken
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> authToken: aTokenStringOrNil [

	authToken := aTokenStringOrNil
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> clientScopeId [

	^ clientScopeId ifNil: [ clientScopeId := UUID new asString ]
]

{ #category : 'lifecycle' }
MCPStreamableHttpClientTransport >> close [

	sessionId ifNotNil: [
		connectionGeneration := (connectionGeneration ifNil: [ 0 ]) + 1 ].
	sessionId := nil
]

{ #category : 'testing' }
MCPStreamableHttpClientTransport >> connectionGeneration [

	^ connectionGeneration ifNil: [ connectionGeneration := 0 ]
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> buildRequestHeadersMerging: aHeadersDictionary [

	| merged |
	merged := OrderedDictionary new.
	merged at: 'Content-Type' put: 'application/json'.
	merged at: 'Accept' put: 'application/json, text/event-stream'.
	extraHeaders keysAndValuesDo: [ :k :v | merged at: k put: v ].
	aHeadersDictionary ifNotNil: [
		aHeadersDictionary keysAndValuesDo: [ :k :v |
			merged at: k asString put: v asString ] ].
	(merged keys anySatisfy: [ :k | k asString asLowercase = 'x-mcp-client-scope' ])
		ifFalse: [ merged at: 'X-Mcp-Client-Scope' put: self clientScopeId ].
	(sessionId notNil and: [ (merged includesKey: 'Mcp-Session-Id') not ]) ifTrue: [
		merged at: 'Mcp-Session-Id' put: sessionId ].
	(authToken notNil and: [ (merged includesKey: 'Authorization') not ]) ifTrue: [
		merged at: 'Authorization' put: 'Bearer ' , authToken ].
	^ merged
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> endpointUrl [

	^ endpointUrl
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> endpointUrl: aUrlString [

	endpointUrl := aUrlString
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> extractJsonFromSseBody: anSseString [

	^ self extractJsonFromSseBody: anSseString expectedId: nil
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> extractJsonFromSseBody: anSseString expectedId: expectedIdOrNil [

	| events dataLines flushEvent matchedResponse fallbackResponse |
	events := OrderedCollection new.
	dataLines := OrderedCollection new.
	flushEvent := [
		              dataLines notEmpty ifTrue: [
			              events add: (String lf join: dataLines).
			              dataLines removeAll ] ].
	anSseString linesDo: [ :line |
		line isEmpty
			ifTrue: [ flushEvent value ]
			ifFalse: [
				(line beginsWith: 'data:') ifTrue: [
					| payload |
					payload := line allButFirst: 5.
					(payload beginsWith: ' ') ifTrue: [ payload := payload allButFirst: 1 ].
					dataLines add: payload ] ] ].
	flushEvent value.
	matchedResponse := nil.
	fallbackResponse := nil.
	events do: [ :rawEvent |
		| decoded |
		decoded := [ self jsonCodec decode: rawEvent ] on: Error do: [ nil ].
		decoded isDictionary ifTrue: [
			(decoded includesKey: 'method')
				ifTrue: [
					(decoded includesKey: 'id') ifFalse: [
						self handleServerNotification: decoded ] ]
				ifFalse: [
					(decoded includesKey: 'id') ifTrue: [
						| respId |
						respId := decoded at: 'id'.
						expectedIdOrNil
							ifNil: [ fallbackResponse := rawEvent ]
							ifNotNil: [
								(respId = expectedIdOrNil or: [
									 respId isNil and: [ decoded includesKey: 'error' ] ])
									ifTrue: [ matchedResponse ifNil: [ matchedResponse := rawEvent ] ]
									ifFalse: [ fallbackResponse ifNil: [ fallbackResponse := rawEvent ] ] ] ] ] ] ].
	^ matchedResponse ifNil: [
		  fallbackResponse ifNil: [ events ifEmpty: [ nil ] ifNotEmpty: [ events last ] ] ]
]

{ #category : 'configuring' }
MCPStreamableHttpClientTransport >> headerAt: aKey put: aValue [

	extraHeaders at: aKey asString put: aValue asString
]

{ #category : 'initialization' }
MCPStreamableHttpClientTransport >> initialize [

	super initialize.
	timeoutSeconds := 65.
	extraHeaders := OrderedDictionary new.
	connectionGeneration := 0.
	clientScopeId := UUID new asString
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> processHttpStatus: statusInteger contentType: contentTypeString body: bodyString responseHeaders: respHeaders [

	^ self
		  processHttpStatus: statusInteger
		  contentType: contentTypeString
		  body: bodyString
		  responseHeaders: respHeaders
		  expectedId: nil
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> processHttpStatus: statusInteger contentType: contentTypeString body: bodyString responseHeaders: respHeaders expectedId: expectedIdOrNil [

	| normalizedBody decoded err |
	(respHeaders at: 'Mcp-Session-Id' ifAbsent: [
		 respHeaders at: 'mcp-session-id' ifAbsent: [ nil ] ]) ifNotNil: [ :sid |
		sessionId := sid ].
	statusInteger = 202 ifTrue: [ ^ nil ].
	normalizedBody := ((contentTypeString ifNil: [ '' ]) asLowercase includesSubstring:
		                   'text/event-stream')
		                  ifTrue: [
			                  self
				                  extractJsonFromSseBody: (bodyString ifNil: [ '' ])
				                  expectedId: expectedIdOrNil ]
		                  ifFalse: [ bodyString ].
	(statusInteger between: 200 and: 299) ifFalse: [
		(normalizedBody notNil and: [ normalizedBody trimBoth notEmpty ]) ifTrue: [
			decoded := [ self jsonCodec decode: normalizedBody ] on: Error do: [ nil ].
			(decoded isDictionary and: [ (decoded at: 'error' ifAbsent: [ nil ]) isDictionary ])
				ifTrue: [
					err := decoded at: 'error'.
					MCPError
						signalCode: (err at: 'code' ifAbsent: [ -32603 ])
						message: (err at: 'message' ifAbsent: [ 'HTTP ' , statusInteger printString ])
						httpStatus: statusInteger
						data: (err at: 'data' ifAbsent: [ nil ]) ] ].
		MCPError
			signalCode: -32603
			message: 'MCP HTTP error ' , statusInteger printString
			httpStatus: statusInteger ].
	^ normalizedBody
]

{ #category : 'sending' }
MCPStreamableHttpClientTransport >> sendJson: aJsonString headers: aHeadersDictionary [

	^ self
		  sendJson: aJsonString
		  headers: aHeadersDictionary
		  expectedId: nil
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> sendJson: aJsonString headers: aHeadersDictionary expectedId: expectedIdOrNil [

	| headers |
	headers := self buildRequestHeadersMerging: aHeadersDictionary.
	self class isWebFetchPreferred ifTrue: [
		^ self
			  sendViaWebFetchJson: aJsonString
			  headers: headers
			  expectedId: expectedIdOrNil ].
	^ self
		  sendViaZincJson: aJsonString
		  headers: headers
		  expectedId: expectedIdOrNil
]

{ #category : 'sending' }
MCPStreamableHttpClientTransport >> sendRequestDictionary: aPayloadDictionary expectedId: expectedId headers: aHeadersDictionary [

	| rawRequest rawResponse |
	rawRequest := self jsonCodec encode: aPayloadDictionary.
	rawResponse := self
		               sendJson: rawRequest
		               headers: aHeadersDictionary
		               expectedId: expectedId.
	(rawResponse isNil or: [ rawResponse trimBoth isEmpty ]) ifTrue: [ ^ nil ].
	^ self jsonCodec decode: rawResponse
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> sendViaWebFetchJson: aJsonString headers: mergedHeaders expectedId: expectedIdOrNil [

	| wfClass req resp respHeaders body ct |
	wfClass := Smalltalk globals at: #WebFetch.
	req := wfClass request: endpointUrl.
	req method: #POST.
	mergedHeaders keysAndValuesDo: [ :k :v | req headerAt: k put: v ].
	req body: aJsonString.
	timeoutSeconds ifNotNil: [ req timeout: timeoutSeconds seconds ].
	resp := req fetch.
	respHeaders := OrderedDictionary new.
	resp headersDo: [ :k :v | respHeaders at: k put: v ].
	ct := respHeaders at: 'content-type' ifAbsent: [
		      respHeaders at: 'Content-Type' ifAbsent: [ 'application/json' ] ].
	body := resp contents.
	(body isKindOf: ByteArray) ifTrue: [ body := body utf8Decoded ].
	^ self
		  processHttpStatus: resp status
		  contentType: ct
		  body: body asString
		  responseHeaders: respHeaders
		  expectedId: expectedIdOrNil
]

{ #category : 'private' }
MCPStreamableHttpClientTransport >> sendViaZincJson: aJsonString headers: mergedHeaders expectedId: expectedIdOrNil [

	| client znResp respHeaders ct body |
	client := ZnClient new.
	^ [
		  client
			  url: endpointUrl;
			  timeout: timeoutSeconds;
			  entity: (ZnEntity with: aJsonString type: ZnMimeType applicationJson).
		  mergedHeaders keysAndValuesDo: [ :k :v |
			  k asLowercase = 'content-type' ifFalse: [ client headerAt: k put: v ] ].
		  client method: #POST.
		  client execute.
		  znResp := client response.
		  respHeaders := OrderedDictionary new.
		  znResp headers headersDo: [ :k :v | respHeaders at: k asString put: v asString ].
		  ct := znResp contentType ifNil: [ '' ] ifNotNil: [ :m | m printString ].
		  body := znResp entity
			          ifNil: [ '' ]
			          ifNotNil: [ :ent |
				          ent contents
					          ifNil: [ '' ]
					          ifNotNil: [ :c |
						          c isString
							          ifTrue: [ c ]
							          ifFalse: [ c asByteArray utf8Decoded ] ] ].
		  self
			  processHttpStatus: znResp statusLine code
			  contentType: ct
			  body: body
			  responseHeaders: respHeaders
			  expectedId: expectedIdOrNil ]
		  ensure: [ [ client close ] on: Error do: [ ] ]
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> sessionId [

	^ sessionId
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> timeoutSeconds [

	^ timeoutSeconds
]

{ #category : 'accessing' }
MCPStreamableHttpClientTransport >> timeoutSeconds: aNumber [

	timeoutSeconds := aNumber
]
