"
I am a Spec2 Workbench presenter for controlling the live Pharo `MCPPharoServer` on `127.0.0.1`, copying ready-to-paste MCP host configuration snippets, and inspecting incoming/outgoing JSON-RPC 2.0 traffic.
"
Class {
	#name : 'MCPWorkbenchPresenter',
	#superclass : 'SpPresenter',
	#instVars : [
		'portInput',
		'profileDropList',
		'statusLabel',
		'startButton',
		'stopButton',
		'refreshButton',
		'configText',
		'trafficTable'
	],
	#category : 'MCP-UI',
	#package : 'MCP-UI'
}

{ #category : 'world menu' }
MCPWorkbenchPresenter class >> menuCommandOn: aBuilder [

	<worldMenu>
	(aBuilder item: #'MCP Server Workbench')
		parent: #Tools;
		order: 495;
		action: [ self open ];
		help: 'Control the live Pharo Model Context Protocol (MCP) localhost server and inspect JSON-RPC traffic.'
]

{ #category : 'opening' }
MCPWorkbenchPresenter class >> open [

	<script>
	^ self new open
]

{ #category : 'layout' }
MCPWorkbenchPresenter >> defaultLayout [

	^ SpBoxLayout newTopToBottom
		  spacing: 6;
		  add: (SpBoxLayout newLeftToRight
				   spacing: 6;
				   vAlignCenter;
				   add: (self newLabel label: 'Port:') expand: false;
				   add: portInput withConstraints: [ :c | c width: 80; height: 28 ];
				   add: (self newLabel label: 'Profile:') expand: false;
				   add: profileDropList withConstraints: [ :c | c width: 150; height: 28 ];
				   add: startButton withConstraints: [ :c | c width: 82; height: 28 ];
				   add: stopButton withConstraints: [ :c | c width: 82; height: 28 ];
				   add: refreshButton withConstraints: [ :c | c width: 88; height: 28 ];
				   add: statusLabel;
				   yourself)
		  height: 32;
		  add: (self newLabel label: 'Client Configuration JSON (127.0.0.1):') height: 22;
		  add: configText height: 110;
		  add: (self newLabel label: 'Recent JSON-RPC 2.0 Traffic:') height: 22;
		  add: trafficTable;
		  yourself
]

{ #category : 'initialization' }
MCPWorkbenchPresenter >> initializePresenters [

	portInput := self newTextInput
		             text: '8099';
		             yourself.
	profileDropList := self newDropList
		                   items: #( #readOnly #development #full );
		                   selectItem: #readOnly;
		                   yourself.
	statusLabel := self newLabel
		               label: 'Stopped';
		               yourself.
	startButton := self newButton
		               label: 'Start';
		               action: [ self startServer ];
		               yourself.
	stopButton := self newButton
		              label: 'Stop';
		              action: [ self stopServer ];
		              yourself.
	refreshButton := self newButton
		                 label: 'Refresh';
		                 action: [ self refreshView ];
		                 yourself.
	configText := self newText
		              beNotEditable;
		              text: 'Start the server to generate MCP client JSON config.';
		              yourself.
	trafficTable := self newTable
		                addColumn: ((SpStringTableColumn
				                  title: 'Dir'
				                  evaluated: [ :e | (e at: #direction) asString ]) width: 48);
		                addColumn: ((SpStringTableColumn
				                  title: 'Time'
				                  evaluated: [ :e | (e at: #timestamp) asTime printString ]) width: 118);
		                addColumn: (SpStringTableColumn
				                 title: 'JSON-RPC Payload'
				                 evaluated: [ :e | STONJSON toString: (e at: #payload) ]);
		                yourself.
	self refreshView
]

{ #category : 'initialization' }
MCPWorkbenchPresenter >> initializeWindow: aWindowPresenter [

	aWindowPresenter
		title: 'Pharo MCP Server Workbench';
		initialExtent: 760 @ 500
]

{ #category : 'actions' }
MCPWorkbenchPresenter >> refreshView [

	| http |
	http := MCPPharoServer currentHttpServer.
	(http notNil and: [ http isRunning ])
		ifTrue: [
			portInput text: http actualPort printString.
			profileDropList selectItem: http server capabilityProfile.
			statusLabel label:
				'Running on ' , http endpointUrl , ' (#' , http server capabilityProfile asString , ')'.
			configText text: http clientConfigJson.
			trafficTable items: http server trafficLog ]
		ifFalse: [
			statusLabel label: 'Stopped'.
			trafficTable items: #(  ) ]
]

{ #category : 'actions' }
MCPWorkbenchPresenter >> startServer [

	| port profile |
	port := [ portInput text asString trimBoth asInteger ]
		        on: Error
		        do: [ 8099 ].
	(port isNil or: [ port < 0 ]) ifTrue: [ port := 8099 ].
	profile := profileDropList selectedItem ifNil: [ #readOnly ].
	MCPPharoServer startOnPort: port profile: profile.
	self refreshView
]

{ #category : 'actions' }
MCPWorkbenchPresenter >> stopServer [

	MCPPharoServer stopCurrent.
	self refreshView
]
