//
//  SSEParser.swift
//  CGNetworking
//
//  Parser for Server-Sent Events (SSE) protocol
//

import Foundation

/// Parses Server-Sent Events according to the W3C specification
/// https://www.w3.org/TR/eventsource/
final class SSEParser {

    private var buffer: Data = Data()
    private var currentEvent: String = "message"
    private var currentData: [String] = []
    private var currentId: String?
    private var currentRetry: Int?

    /// Appends incoming data to the buffer
    func append(_ data: Data) {
        buffer.append(data)
    }

    /// Parses buffered data and returns complete events
    func parseEvents() -> [SSEEvent] {
        var events: [SSEEvent] = []

        guard let bufferString = String(data: buffer, encoding: .utf8) else {
            return events
        }

        // Split by lines (handles both \n and \r\n)
        let lines = bufferString.components(separatedBy: .newlines)

        // Keep the last incomplete line in the buffer
        var processedLength = 0

        for (index, line) in lines.enumerated() {
            // Check if this is the last line and it might be incomplete
            let isLastLine = index == lines.count - 1

            if isLastLine && !line.isEmpty {
                // This might be an incomplete line, keep it in the buffer
                break
            }

            // Process the line
            if line.isEmpty {
                // Empty line signals end of event
                if !currentData.isEmpty {
                    let dataString = currentData.joined(separator: "\n")
                    let event = SSEEvent(
                        event: currentEvent,
                        data: dataString,
                        id: currentId,
                        retry: currentRetry
                    )
                    events.append(event)

                    // Reset for next event (but keep id and retry)
                    currentEvent = "message"
                    currentData = []
                }
            } else if line.hasPrefix(":") {
                // Comment line, ignore
            } else {
                // Parse field
                parseLine(line)
            }

            // Track processed length
            if let lineData = line.data(using: .utf8) {
                processedLength += lineData.count + 1 // +1 for newline
            } else {
                processedLength += 1 // Just newline
            }
        }

        // Remove processed data from buffer
        if processedLength > 0 && processedLength <= buffer.count {
            buffer.removeFirst(min(processedLength, buffer.count))
        }

        return events
    }

    private func parseLine(_ line: String) {
        // SSE line format: "field: value" or "field:value"
        if let colonIndex = line.firstIndex(of: ":") {
            let field = String(line[..<colonIndex])
            var value = String(line[line.index(after: colonIndex)...])

            // Remove leading space if present (per SSE spec)
            if value.hasPrefix(" ") {
                value = String(value.dropFirst())
            }

            switch field {
            case "event":
                currentEvent = value

            case "data":
                currentData.append(value)

            case "id":
                // ID must not contain null character
                if !value.contains("\0") {
                    currentId = value
                }

            case "retry":
                // Retry must be a valid integer
                if let retryValue = Int(value) {
                    currentRetry = retryValue
                }

            default:
                // Unknown field, ignore per spec
                break
            }
        } else {
            // Line with no colon is treated as field with empty value
            switch line {
            case "data":
                currentData.append("")
            default:
                // Ignore unknown fields
                break
            }
        }
    }

    /// Resets the parser state
    func reset() {
        buffer.removeAll()
        currentEvent = "message"
        currentData.removeAll()
        currentId = nil
        currentRetry = nil
    }
}
