//
//  SSEEvent.swift
//  CGNetworking
//
//  Server-Sent Events (SSE) event model
//

import Foundation

/// Represents a single Server-Sent Event
public struct SSEEvent {
    /// The event type (defaults to "message" if not specified)
    public let event: String

    /// The event data
    public let data: String

    /// The event ID (optional, used for reconnection)
    public let id: String?

    /// Retry interval in milliseconds (optional)
    public let retry: Int?

    public init(event: String = "message", data: String, id: String? = nil, retry: Int? = nil) {
        self.event = event
        self.data = data
        self.id = id
        self.retry = retry
    }
}

/// Connection state for SSE stream
public enum SSEConnectionState {
    case connecting
    case open
    case closed
}

/// Errors that can occur during SSE streaming
public enum SSEError: Error {
    case invalidURL
    case connectionFailed(Error)
    case streamClosed
    case parsingError(String)
}
