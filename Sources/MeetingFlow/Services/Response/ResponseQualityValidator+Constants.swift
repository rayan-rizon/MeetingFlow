import Foundation

extension ResponseQualityValidator {
    static let verbatimBlocklist: [String] = [
        "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details",
    ]

    static let fillerPhrases: [String] = [
        "Certainly!",
        "Certainly,",
        "Absolutely!",
        "Absolutely,",
        "Sure!",
        "Sure,",
        "Of course!",
        "Of course,",
        "That's an excellent question",
        "What a great question",
        "I'm glad you asked",
        "Thanks for asking",
        "Thank you for asking",
        "Well, that's a really good question",
        "So, great question",
    ]

    static let trailingConnectorWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "because", "if", "when", "while",
        "with", "for", "from", "to", "of", "in", "on", "at", "by", "into", "onto",
        "about", "through", "using", "via", "as", "that", "which", "who", "where", "than",
        "had", "was", "were", "have", "has", "is", "are", "been", "being",
        "I", "we", "my", "our", "they", "their", "its", "he", "she", "it",
        "also", "then", "especially", "particularly", "specifically",
        "just", "really", "very", "not", "even", "still", "already",
        "this", "these", "those", "such", "each", "every", "both",
        "either", "neither", "another", "other"
    ]
}
