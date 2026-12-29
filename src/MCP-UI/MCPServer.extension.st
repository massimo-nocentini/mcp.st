Extension { #name : 'MCPServer' }

{ #category : '*MCP-UI' }
MCPServer >> inspectionTools: aBuilder [

	<inspectorPresentationOrder: 0 title: 'MCP Tools'>
	| table |
	table := aBuilder newTable.
	table
		addColumn: ((SpStringTableColumn title: 'Tool' evaluated: #name) width: 180);
		addColumn: ((SpStringTableColumn
				 title: 'Profile'
				 evaluated: [ :t | '#' , t requiredProfile asString ]) width: 110);
		addColumn: (SpStringTableColumn
				 title: 'Description'
				 evaluated: [ :t | t description ifNil: [ '' ] ]);
		items: self visibleTools asArray.
	^ table
]

{ #category : '*MCP-UI' }
MCPServer >> inspectionTraffic: aBuilder [

	<inspectorPresentationOrder: 10 title: 'MCP Traffic'>
	| table |
	table := aBuilder newTable.
	table
		addColumn: ((SpStringTableColumn
				 title: 'Dir'
				 evaluated: [ :e | (e at: #direction) asString ]) width: 50);
		addColumn: (SpStringTableColumn
				 title: 'Payload'
				 evaluated: [ :e | STONJSON toString: (e at: #payload) ]);
		items: self trafficLog.
	^ table
]
