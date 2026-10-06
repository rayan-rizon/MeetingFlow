import Foundation

/// Capture before opening a picker or starting asynchronous profile work.
/// The generation also invalidates A → B → A account/profile round trips.
struct ProfileMutationContext: Equatable, Sendable {
    let generation: UUID
    let profileID: UUID
    let userID: String?
}
