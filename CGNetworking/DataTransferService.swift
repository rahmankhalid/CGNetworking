//
//  DataTransferService.swift
//  Networking
//
//  Created by Khalid Rahman on 13/06/2021.
//

import Foundation

public protocol DataTransferService {
    typealias CompletionHandler<T> = (Result<T, DataTransferError>) -> Void

    @discardableResult
    func request<T: Decodable, E: ResponseRequestable>(with endpoint: E,
                                                       completion: @escaping CompletionHandler<T>) -> NetworkCancellable? where E.Response == T
    @discardableResult
    func request<E: ResponseRequestable>(with endpoint: E,
                                         completion: @escaping CompletionHandler<Void>) -> NetworkCancellable? where E.Response == Void

    @discardableResult
    func multipartRequest<T: Decodable, E: ResponseRequestable>(with endpoint: E,
                                                                completion: @escaping CompletionHandler<T>) -> NetworkCancellable? where E.Response == T

    /// Connects to a Server-Sent Events (SSE) stream
    /// - Parameters:
    ///   - endpoint: The endpoint to connect to
    ///   - onEvent: Callback for each received event
    ///   - onStateChange: Callback for connection state changes
    ///   - onError: Callback for errors
    /// - Returns: A cancellable object to stop the stream
    @discardableResult
    func connectSSE(with endpoint: Requestable,
                    onEvent: @escaping (SSEEvent) -> Void,
                    onStateChange: @escaping (SSEConnectionState) -> Void,
                    onError: @escaping (SSEError) -> Void) -> SSECancellable
}

public protocol DataTransferErrorResolver {
    func resolve(error: NetworkError) -> Error
}

public protocol ResponseDecoder {
    func decode<T: Decodable>(_ data: Data) throws -> T
}

public protocol DataTransferErrorLogger {
    func log(error: Error)
}

// MARK:- Default Data Transfer Service

public final class DefaultDataTransferService {

    private let networkService: NetworkService
    private let sseService: SSEService
    private let errorResolver: DataTransferErrorResolver
    private let errorLogger: DataTransferErrorLogger

    public init(with networkService: NetworkService,
                sseService: SSEService? = nil,
                errorResolver: DataTransferErrorResolver = DefaultDataTransferErrorResolver(),
                errorLogger: DataTransferErrorLogger = DefaultDataTransferErrorLogger()) {
        self.networkService = networkService

        // Create SSE service with the same config as network service if not provided
        if let sseService = sseService {
            self.sseService = sseService
        } else if let defaultNetworkService = networkService as? DefaultNetworkService {
            self.sseService = DefaultSSEService(config: defaultNetworkService.config)
        } else {
            // Fallback - create with minimal config
            self.sseService = DefaultSSEService(config: NetworkConfig(baseURL: URL(string: "https://localhost")!))
        }

        self.errorResolver = errorResolver
        self.errorLogger = errorLogger
    }
}

extension DefaultDataTransferService: DataTransferService {

    public func request<T: Decodable, E: ResponseRequestable>(with endpoint: E,
                                                              completion: @escaping CompletionHandler<T>) -> NetworkCancellable? where E.Response == T {
        return self.networkService.request(endpoint: endpoint) { result in
            switch result {
            case .success(let data):
                let result: Result<T, DataTransferError> = self.decode(data: data, decoder: endpoint.responseDecoder)
                DispatchQueue.main.async { return completion(result) }
            case .failure(let error):
                self.errorLogger.log(error: error)
                let error = self.resolve(networkError: error)
                DispatchQueue.main.async { return completion(.failure(error)) }
            }
        }
    }

    public func request<E>(with endpoint: E, completion: @escaping CompletionHandler<Void>) -> NetworkCancellable? where E : ResponseRequestable, E.Response == Void {
        return self.networkService.request(endpoint: endpoint) { result in
            switch result {
            case .success:
                DispatchQueue.main.async { return completion(.success(())) }
            case .failure(let error):
                self.errorLogger.log(error: error)
                let error = self.resolve(networkError: error)
                DispatchQueue.main.async { return completion(.failure(error)) }
            }
        }
    }
    
    public func multipartRequest<T: Decodable, E: ResponseRequestable>(with endpoint: E,
                                                                       completion: @escaping CompletionHandler<T>) -> NetworkCancellable? where E.Response == T {
        return self.networkService.multipartRequest(endpoint: endpoint) { result in
            switch result {
            case .success(let data):
                let result: Result<T, DataTransferError> = self.decode(data: data, decoder: endpoint.responseDecoder)
                DispatchQueue.main.async { return completion(result) }
            case .failure(let error):
                self.errorLogger.log(error: error)
                let error = self.resolve(networkError: error)
                DispatchQueue.main.async { return completion(.failure(error)) }
            }
        }
    }

    public func connectSSE(with endpoint: Requestable,
                          onEvent: @escaping (SSEEvent) -> Void,
                          onStateChange: @escaping (SSEConnectionState) -> Void,
                          onError: @escaping (SSEError) -> Void) -> SSECancellable {
        return sseService.connect(
            with: endpoint,
            onEvent: onEvent,
            onStateChange: onStateChange,
            onError: { [weak self] error in
                self?.errorLogger.log(error: error)
                onError(error)
            }
        )
    }

    // MARK: - Private
    private func decode<T: Decodable>(data: Data?, decoder: ResponseDecoder) -> Result<T, DataTransferError> {
        do {
            guard let data = data else { return .failure(.noResponse) }
            let result: T = try decoder.decode(data)
            return .success(result)
        } catch {
            self.errorLogger.log(error: error)
            return .failure(.parsing(error))
        }
    }

    private func resolve(networkError error: NetworkError) -> DataTransferError {
        let resolvedError = self.errorResolver.resolve(error: error)
        return resolvedError is NetworkError ? .networkFailure(error) : .resolvedNetworkFailure(resolvedError)
    }
    
}

// ----------------------
// MARK: - Logger
// ----------------------

public final class DefaultDataTransferErrorLogger: DataTransferErrorLogger {
    public init() { }

    public func log(error: Error) {            
        printIfDebug("-------------")
        printIfDebug("\(error)")
    }
}

// ----------------------
// MARK: - Error Resolver
// ----------------------

public class DefaultDataTransferErrorResolver: DataTransferErrorResolver {
    public init() { }
    public func resolve(error: NetworkError) -> Error {
        return error
    }
}

// ----------------------
// MARK: - Response Decoders
// ----------------------

public class JSONResponseDecoder: ResponseDecoder {
    private let jsonDecoder = JSONDecoder()
    public init() { }
    public func decode<T: Decodable>(_ data: Data) throws -> T {
        return try jsonDecoder.decode(T.self, from: data)
    }
}

public class RawDataResponseDecoder: ResponseDecoder {
    public init() { }

    enum CodingKeys: String, CodingKey {
        case `default` = ""
    }
    public func decode<T: Decodable>(_ data: Data) throws -> T {
        if T.self is Data.Type, let data = data as? T {
            return data
        } else {
            let context = DecodingError.Context(codingPath: [CodingKeys.default], debugDescription: "Expected Data type")
            throw Swift.DecodingError.typeMismatch(T.self, context)
        }
    }
}
