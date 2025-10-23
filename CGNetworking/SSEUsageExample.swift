//
//  SSEUsageExample.swift
//  CGNetworking
//
//  Example usage of Server-Sent Events (SSE) functionality
//

import Foundation

/*

 EXAMPLE 1: Basic SSE Connection

 This example shows how to connect to an SSE endpoint and receive events.

 */

func basicSSEExample() {
    // 1. Create network configuration
    let config = NetworkConfig(
        baseURL: URL(string: "https://api.example.com")!,
        headers: ["Authorization": "Bearer your-token"],
        queryParameters: [:]
    )

    // 2. Create network service
    let networkService = DefaultNetworkService(config: config)

    // 3. Create data transfer service
    let dataTransferService = DefaultDataTransferService(with: networkService)

    // 4. Define your SSE endpoint
    struct SSEEndpoint: Requestable {
        var path: Any = "/events/stream"
        var method: HTTPMethodType = .get
        var headerParameters: [String: String] = [:]
        var queryParametersEncodable: Encodable? = nil
        var queryParameters: [String: String] = [:]
        var bodyParameters: [String: Any]? = nil
        var bodyParametersEncodable: Encodable? = nil
        var bodyEncoding: BodyEncoding = .jsonSerializationData
        var formFields: [String: Any] = [:]
        var imageData: [String: Data] = [:]
    }

    let endpoint = SSEEndpoint()

    // 5. Connect to SSE stream
    let connection = dataTransferService.connectSSE(
        with: endpoint,
        onEvent: { event in
            print("Received event: \(event.event)")
            print("Data: \(event.data)")

            // Handle different event types
            switch event.event {
            case "message":
                print("Generic message: \(event.data)")
            case "update":
                print("Update event: \(event.data)")
            case "notification":
                print("Notification: \(event.data)")
            default:
                print("Unknown event type: \(event.event)")
            }
        },
        onStateChange: { state in
            switch state {
            case .connecting:
                print("Connecting to SSE stream...")
            case .open:
                print("SSE connection established")
            case .closed:
                print("SSE connection closed")
            }
        },
        onError: { error in
            print("SSE error: \(error)")

            switch error {
            case .invalidURL:
                print("Invalid URL provided")
            case .connectionFailed(let underlyingError):
                print("Connection failed: \(underlyingError)")
            case .streamClosed:
                print("Stream was closed")
            case .parsingError(let message):
                print("Parsing error: \(message)")
            }
        }
    )

    // 6. Later, cancel the connection when done
    // connection.cancel()
}

/*

 EXAMPLE 2: SSE with JSON Decoding

 This example shows how to decode JSON data from SSE events.

 */

struct NotificationData: Codable {
    let title: String
    let message: String
    let timestamp: Date
}

func sseWithJSONDecoding() {
    let config = NetworkConfig(
        baseURL: URL(string: "https://api.example.com")!,
        headers: [:],
        queryParameters: [:]
    )

    let networkService = DefaultNetworkService(config: config)
    let dataTransferService = DefaultDataTransferService(with: networkService)

    struct NotificationsEndpoint: Requestable {
        var path: Any = "/notifications/stream"
        var method: HTTPMethodType = .get
        var headerParameters: [String: String] = [:]
        var queryParametersEncodable: Encodable? = nil
        var queryParameters: [String: String] = [:]
        var bodyParameters: [String: Any]? = nil
        var bodyParametersEncodable: Encodable? = nil
        var bodyEncoding: BodyEncoding = .jsonSerializationData
        var formFields: [String: Any] = [:]
        var imageData: [String: Data] = [:]
    }

    let endpoint = NotificationsEndpoint()
    let decoder = JSONDecoder()

    let connection = dataTransferService.connectSSE(
        with: endpoint,
        onEvent: { event in
            // Decode JSON data
            if let jsonData = event.data.data(using: .utf8),
               let notification = try? decoder.decode(NotificationData.self, from: jsonData) {
                print("Title: \(notification.title)")
                print("Message: \(notification.message)")
                print("Time: \(notification.timestamp)")
            }
        },
        onStateChange: { state in
            print("State: \(state)")
        },
        onError: { error in
            print("Error: \(error)")
        }
    )

    // Store connection reference to keep it alive
    // Cancel when done: connection.cancel()
}

/*

 EXAMPLE 3: SSE with Automatic Reconnection

 This example shows how to implement automatic reconnection on connection failure.

 */

class SSEManager {
    private var connection: SSECancellable?
    private let dataTransferService: DataTransferService
    private let endpoint: Requestable
    private var shouldReconnect = true
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 5

    init(dataTransferService: DataTransferService, endpoint: Requestable) {
        self.dataTransferService = dataTransferService
        self.endpoint = endpoint
    }

    func connect() {
        connection = dataTransferService.connectSSE(
            with: endpoint,
            onEvent: { [weak self] event in
                self?.handleEvent(event)
            },
            onStateChange: { [weak self] state in
                self?.handleStateChange(state)
            },
            onError: { [weak self] error in
                self?.handleError(error)
            }
        )
    }

    func disconnect() {
        shouldReconnect = false
        connection?.cancel()
    }

    private func handleEvent(_ event: SSEEvent) {
        print("Event: \(event.event) - \(event.data)")

        // Reset reconnect attempts on successful event
        reconnectAttempts = 0
    }

    private func handleStateChange(_ state: SSEConnectionState) {
        switch state {
        case .connecting:
            print("Connecting...")
        case .open:
            print("Connected")
            reconnectAttempts = 0
        case .closed:
            print("Connection closed")
            attemptReconnect()
        }
    }

    private func handleError(_ error: SSEError) {
        print("Error occurred: \(error)")
        attemptReconnect()
    }

    private func attemptReconnect() {
        guard shouldReconnect && reconnectAttempts < maxReconnectAttempts else {
            print("Max reconnection attempts reached")
            return
        }

        reconnectAttempts += 1
        let delay = min(pow(2.0, Double(reconnectAttempts)), 30.0) // Exponential backoff, max 30s

        print("Reconnecting in \(delay) seconds (attempt \(reconnectAttempts)/\(maxReconnectAttempts))")

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.connect()
        }
    }
}

/*

 EXAMPLE 4: Real-time Chat with SSE

 This example demonstrates a real-time chat application using SSE.

 */

struct ChatMessage: Codable {
    let id: String
    let user: String
    let message: String
    let timestamp: Date
}

class ChatViewController {
    private var sseConnection: SSECancellable?
    private let dataTransferService: DataTransferService

    init(dataTransferService: DataTransferService) {
        self.dataTransferService = dataTransferService
    }

    func startListening(roomId: String) {
        struct ChatEndpoint: Requestable {
            var path: Any
            var method: HTTPMethodType = .get
            var headerParameters: [String: String] = [:]
            var queryParametersEncodable: Encodable? = nil
            var queryParameters: [String: String] = [:]
            var bodyParameters: [String: Any]? = nil
            var bodyParametersEncodable: Encodable? = nil
            var bodyEncoding: BodyEncoding = .jsonSerializationData
            var formFields: [String: Any] = [:]
            var imageData: [String: Data] = [:]

            init(roomId: String) {
                self.path = "/chat/\(roomId)/stream" as Any
            }
        }

        let endpoint = ChatEndpoint(roomId: roomId)
        let decoder = JSONDecoder()

        sseConnection = dataTransferService.connectSSE(
            with: endpoint,
            onEvent: { [weak self] event in
                // Decode message based on event type
                guard let data = event.data.data(using: .utf8) else { return }

                switch event.event {
                case "message":
                    if let chatMessage = try? decoder.decode(ChatMessage.self, from: data) {
                        self?.displayMessage(chatMessage)
                    }
                case "user_joined":
                    print("User joined: \(event.data)")
                case "user_left":
                    print("User left: \(event.data)")
                case "typing":
                    print("User is typing: \(event.data)")
                default:
                    break
                }
            },
            onStateChange: { state in
                print("Chat connection state: \(state)")
            },
            onError: { error in
                print("Chat error: \(error)")
            }
        )
    }

    func stopListening() {
        sseConnection?.cancel()
    }

    private func displayMessage(_ message: ChatMessage) {
        print("\(message.user): \(message.message)")
        // Update UI with new message
    }
}
