import Foundation

let serviceName = "local.zapret.mac.engine"

@objc protocol EngineService {
    func run(_ payload: Data, block: Bool, id: String, reply: @escaping (String) -> Void)
}
