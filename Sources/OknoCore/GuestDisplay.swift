import Foundation
import IOSurface

/// Экран работающей машины: VNC у обычного движка, SPICE у движка с 3D.
public protocol GuestDisplay: AnyObject, Sendable {
    func key(_ code: UInt32, down: Bool)
    /// buttons: 1 левая, 2 средняя, 4 правая, 8/16 колесо вверх/вниз, 32/64 влево/вправо.
    func pointer(x: Int, y: Int, buttons: UInt8)
    func requestSize(width: Int, height: Int)
    func close()
}

extension RFBClient: GuestDisplay {}
