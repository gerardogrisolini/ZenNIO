//
//  ZenIoC.swift
//  ZenNIO
//
//  Created by Gerardo Grisolini on 25/10/2018.
//

import Foundation
import NIOConcurrencyHelpers

public final class ZenIoC: @unchecked Sendable {
    
    fileprivate var factories = [String: Any]()
    private let lock = NIOLock()
    
    public static let shared = ZenIoC()
    
    private init() {}
    
    public func register<T>(factory: @escaping () -> T) {
        let key = String(describing: T.self)
        lock.withLock {
            factories[key] = factory
        }
    }
    
    public func resolve<T>() -> T {
        let key = String(describing: T.self)
        return lock.withLock {
            if let factory = factories[key] as? () -> T {
                return factory()
            } else {
                fatalError("not found")
            }
        }
    }
}
