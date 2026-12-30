import Foundation

/// Решает, когда показывать кадр гостя: не чаще обновления монитора, но без лишнего ожидания.
/// Раньше каждый кадр ждал следующего обновления, хотя монитор был свободен: терялось до одного кадра.
public struct FramePacer: Sendable {
    public enum Step: Sendable { case draw, wait, sleep }
    private var waiting = false
    private var idle = 1   // сколько обновлений монитора подряд рисовать было нечего
    private var resizing = 0   // сколько ещё обновлений считать, что окно тянут
    public init() {}

    /// Пришёл кадр. true — монитор с прошлого обновления свободен, рисуем сразу.
    public mutating func frame() -> Bool {
        guard idle > 0, resizing == 0 else { waiting = true; return false }
        idle = 0
        waiting = false
        return true
    }
    /// Кадр уже показан вместе с новым размером окна. Пока окно тянут, такие кадры идут один за другим:
    /// обычные ждут обновления монитора, иначе у Metal кончаются свободные кадры и Okno замирает на секунду.
    public mutating func drawn() { waiting = false; idle = 0; resizing = 12 }
    /// Монитор обновился. sleep — кадров давно нет, следить за монитором незачем.
    public mutating func tick() -> Step {
        if resizing > 0 { resizing -= 1 }
        if waiting { waiting = false; idle = 0; return .draw }
        idle += 1
        return idle > 30 ? .sleep : .wait
    }
}
