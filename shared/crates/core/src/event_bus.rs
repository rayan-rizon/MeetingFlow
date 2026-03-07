//! Typed event bus for decoupled module communication.
//!
//! Port of `EventBus.swift` — a thread-safe publish-subscribe event system.
//! Uses tokio broadcast channels instead of Combine.

use tokio::sync::broadcast;

use crate::models::{AiResponse, AudioChunk, ConversationTurn};
use crate::vad::VadEvent;

// ─────────────────────────────────────────────
// MARK: - App Events
// ─────────────────────────────────────────────

/// All typed events flowing through the application's internal event bus.
#[derive(Debug, Clone)]
pub enum AppEvent {
    // Audio pipeline
    AudioChunkReady(AudioChunk),
    SystemAudioChunkReady(AudioChunk),
    VadEvent(VadEvent),

    // STT
    TranscriptionPartial {
        text: String,
        confidence: f32,
    },
    TranscriptionFinal(ConversationTurn),

    // AI
    ResponseGenerationStarted {
        response_id: String,
    },
    ResponseToken {
        token: String,
        response_id: String,
    },
    ResponseComplete(AiResponse),

    // Errors
    ErrorOccurred {
        message: String,
    },
    NetworkStatusChanged {
        is_online: bool,
    },

    // UI (platform layer emits/consumes these)
    OverlayToggleRequested,
    OverlayShowRequested,
    OverlayHideRequested,
    SettingsOpenRequested,
    NewSessionRequested,

    // System
    AppWillTerminate,
}

// ─────────────────────────────────────────────
// MARK: - EventBus
// ─────────────────────────────────────────────

/// Thread-safe, typed publish-subscribe event bus.
/// Uses tokio broadcast channels for async subscriber delivery.
pub struct EventBus {
    sender: broadcast::Sender<AppEvent>,
}

impl EventBus {
    /// Create a new EventBus with a given channel capacity.
    pub fn new(capacity: usize) -> Self {
        let (sender, _) = broadcast::channel(capacity);
        Self { sender }
    }

    /// Publish an event to all subscribers.
    /// Thread-safe; can be called from any thread.
    pub fn publish(&self, event: AppEvent) {
        // broadcast::send returns Err only if there are no receivers — safe to ignore
        let _ = self.sender.send(event);
    }

    /// Subscribe to all events. Returns a receiver that can be used
    /// in an async loop to process events.
    pub fn subscribe(&self) -> broadcast::Receiver<AppEvent> {
        self.sender.subscribe()
    }

    /// Get the current number of active subscribers.
    pub fn subscriber_count(&self) -> usize {
        self.sender.receiver_count()
    }
}

impl Default for EventBus {
    fn default() -> Self {
        Self::new(256)
    }
}

/// Global event bus instance. Platform layers subscribe to this.
pub fn global_event_bus() -> &'static EventBus {
    use once_cell::sync::Lazy;
    static BUS: Lazy<EventBus> = Lazy::new(EventBus::default);
    &BUS
}
