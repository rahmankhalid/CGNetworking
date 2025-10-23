//
//  SSEService.swift
//  CGNetworking
//
//  Service for handling Server-Sent Events (SSE) streams
//

import Foundation

/// Protocol for SSE stream connection
public protocol SSECancellable {
    func cancel()
}

/// Protocol for SSE service
public protocol SSEService {
    /// Connects to an SSE endpoint and streams events
    /// - Parameters:
    ///   - endpoint: The endpoint to connect to
    ///   - onEvent: Callback for each received event
    ///   - onStateChange: Callback for connection state changes
    ///   - onError: Callback for errors
    /// - Returns: A cancellable object to stop the stream
    func connect(
        with endpoint: Requestable,
        onEvent: @escaping (SSEEvent) -> Void,
        onStateChange: @escaping (SSEConnectionState) -> Void,
        onError: @escaping (SSEError) -> Void
    ) -> SSECancellable
}

// MARK: - Default Implementation

final class DefaultSSEService: SSEService {

    private let config: NetworkConfigurable
    private let sessionManager: NetworkSessionManager

    init(config: NetworkConfigurable, sessionManager: NetworkSessionManager = DefaultNetworkSessionManager()) {
        self.config = config
        self.sessionManager = sessionManager
    }

    func connect(
        with endpoint: Requestable,
        onEvent: @escaping (SSEEvent) -> Void,
        onStateChange: @escaping (SSEConnectionState) -> Void,
        onError: @escaping (SSEError) -> Void
    ) -> SSECancellable {

        let connection = SSEConnection(
            endpoint: endpoint,
            config: config,
            sessionManager: sessionManager,
            onEvent: onEvent,
            onStateChange: onStateChange,
            onError: onError
        )

        connection.start()
        return connection
    }
}

// MARK: - SSE Connection

final class SSEConnection: NSObject, SSECancellable {

    private let endpoint: Requestable
    private let config: NetworkConfigurable
    private let sessionManager: NetworkSessionManager
    private let onEvent: (SSEEvent) -> Void
    private let onStateChange: (SSEConnectionState) -> Void
    private let onError: (SSEError) -> Void

    private var task: URLSessionDataTask?
    private var parser: SSEParser
    private var lastEventId: String?

    init(
        endpoint: Requestable,
        config: NetworkConfigurable,
        sessionManager: NetworkSessionManager,
        onEvent: @escaping (SSEEvent) -> Void,
        onStateChange: @escaping (SSEConnectionState) -> Void,
        onError: @escaping (SSEError) -> Void
    ) {
        self.endpoint = endpoint
        self.config = config
        self.sessionManager = sessionManager
        self.onEvent = onEvent
        self.onStateChange = onStateChange
        self.onError = onError
        self.parser = SSEParser()
    }

    func start() {
        do {
            let request = try buildURLRequest(with: endpoint)

            DispatchQueue.main.async { [weak self] in
                self?.onStateChange(.connecting)
            }

            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            task = session.dataTask(with: request)
            task?.resume()

        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.onError(.invalidURL)
            }
        }
    }

    func cancel() {
        task?.cancel()
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange(.closed)
        }
    }

    private func buildURLRequest(with endpoint: Requestable) throws -> URLRequest {
        let url: URL
        if let fullPath = endpoint.path as? URL {
            url = fullPath
        } else {
            let pathString = endpoint.path as? String ?? ""
            url = config.baseURL.appendingPathComponent(pathString)
        }

        guard var urlComponents = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw NetworkError.urlGeneration
        }

        var queryItems = [URLQueryItem]()
        config.queryParameters.forEach {
            queryItems.append(URLQueryItem(name: $0.key, value: $0.value))
        }
        endpoint.queryParameters.forEach {
            queryItems.append(URLQueryItem(name: $0.key, value: $0.value))
        }

        if !queryItems.isEmpty {
            urlComponents.queryItems = queryItems
        }

        guard let finalURL = urlComponents.url else {
            throw NetworkError.urlGeneration
        }

        var request = URLRequest(url: finalURL)
        request.httpMethod = endpoint.method.rawValue

        // Set SSE-specific headers
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        // Add Last-Event-ID header if we have one (for reconnection)
        if let lastEventId = lastEventId {
            request.setValue(lastEventId, forHTTPHeaderField: "Last-Event-ID")
        }

        // Add configured headers
        config.headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }

        // Add endpoint-specific headers
        endpoint.headerParameters.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }

        return request
    }
}

// MARK: - URLSessionDataDelegate

extension SSEConnection: URLSessionDataDelegate {

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {

        guard let httpResponse = response as? HTTPURLResponse else {
            DispatchQueue.main.async { [weak self] in
                self?.onError(.connectionFailed(NetworkError.generic(NSError(domain: "Invalid response", code: -1))))
            }
            completionHandler(.cancel)
            return
        }

        // Check for successful response
        guard (200...299).contains(httpResponse.statusCode) else {
            DispatchQueue.main.async { [weak self] in
                self?.onError(.connectionFailed(NetworkError.error(statusCode: httpResponse.statusCode, data: nil)))
            }
            completionHandler(.cancel)
            return
        }

        // Verify content type
        if let contentType = httpResponse.mimeType, contentType.contains("text/event-stream") {
            DispatchQueue.main.async { [weak self] in
                self?.onStateChange(.open)
            }
            completionHandler(.allow)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onError(.parsingError("Invalid content type"))
            }
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Parse the incoming data for SSE events
        parser.append(data)

        let events = parser.parseEvents()
        for event in events {
            // Update last event ID if present
            if let eventId = event.id {
                lastEventId = eventId
            }

            DispatchQueue.main.async { [weak self] in
                self?.onEvent(event)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled {
                // Intentional cancellation, not an error
                DispatchQueue.main.async { [weak self] in
                    self?.onStateChange(.closed)
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.onError(.connectionFailed(error))
                    self?.onStateChange(.closed)
                }
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onStateChange(.closed)
            }
        }
    }
}
