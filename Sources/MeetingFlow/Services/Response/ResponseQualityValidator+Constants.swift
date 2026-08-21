import Foundation

extension ResponseQualityValidator {
    static let clientCallJargonTerms: [String] = [
        "kafka", "kubernetes", "redis", "cassandra", "graphql", "microservices",
        "event-driven", "latency", "throughput", "sharding", "cqrs", "saga",
        "distributed tracing", "grpc", "terraform", "helm", "istio"
    ]

    static let clientCallSelfFocusedPrefixes: [String] = [
        "i have experience with",
        "i have a lot of experience",
        "my experience with",
        "my background in",
        "in my experience,",
        "i've spent years",
        "i've worked extensively",
        "i've been doing this",
        "i spent several years",
        "i led the",
        "i built the",
        "i managed the",
        "at my previous company",
        "at my last company"
    ]

    static let clientCallPreferredOpeners: [String] = [
        "absolutely", "happy to help", "it sounds like", "from your perspective",
        "for your situation", "the key thing for you", "that makes sense"
    ]

    static let knownMergedFragments: [String] = [
        "thekey", "themost", "focuson", "goingwell", "digginginto", "directlytranslates",
        "toreproduce", "confirmthe", "meantthat", "duringpeak", "wherethe",
        "increasedoperational", "latencyona", "stabledelivery", "criticalincidents",
        "apidesigns", "directlydrive", "thismeant", "thisallowed", "myapproach",
        "asituation", "irecall", "forthat", "andthe", "notesennett", "approacheshare"
    ]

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
