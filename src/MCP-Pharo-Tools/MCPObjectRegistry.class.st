"
I maintain a bounded LRU handle table (`obj_1`, `obj_2`, ...) pinning live Smalltalk objects returned by `pharo_eval` for follow-up `pharo_inspect` queries without leaking unbounded object memory.
"
Class {
	#name : 'MCPObjectRegistry',
	#superclass : 'Object',
	#instVars : [
		'entries',
		'nextId',
		'maxEntries',
		'mutex'
	],
	#category : 'MCP-Pharo-Tools',
	#package : 'MCP-Pharo-Tools'
}

{ #category : 'accessing' }
MCPObjectRegistry >> at: aHandleString ifAbsent: aBlock [

	^ mutex critical: [
		  entries at: aHandleString asString ifPresent: [ :val |
			  "Refresh LRU position"
			  entries removeKey: aHandleString asString.
			  entries at: aHandleString asString put: val.
			  val ] ifAbsent: aBlock ]
]

{ #category : 'removing' }
MCPObjectRegistry >> clear [

	mutex critical: [ entries removeAll ]
]

{ #category : 'initialization' }
MCPObjectRegistry >> initialize [

	super initialize.
	entries := OrderedDictionary new.
	nextId := 1.
	maxEntries := 128.
	mutex := Semaphore forMutualExclusion
]

{ #category : 'accessing' }
MCPObjectRegistry >> maxEntries [

	^ maxEntries
]

{ #category : 'accessing' }
MCPObjectRegistry >> maxEntries: anInteger [

	maxEntries := anInteger
]

{ #category : 'registration' }
MCPObjectRegistry >> register: anObject [

	| handle |
	^ mutex critical: [
		  entries size >= maxEntries ifTrue: [
			  entries removeKey: entries keys first ].
		  handle := 'obj_' , nextId printString.
		  nextId := nextId + 1.
		  entries at: handle put: anObject.
		  handle ]
]

{ #category : 'removing' }
MCPObjectRegistry >> release: aHandleString [

	^ mutex critical: [
		  | existed |
		  existed := entries includesKey: aHandleString asString.
		  entries removeKey: aHandleString asString ifAbsent: [ ].
		  existed ]
]

{ #category : 'accessing' }
MCPObjectRegistry >> size [

	^ mutex critical: [ entries size ]
]
