import Foundation

/// The starter deck: 30 truths + 30 dares (original wording, friendly PG-13). Ids are stable so saved games keep
/// their "used" marks when the wording changes. Starter cards fill in when the players' own cards run out
/// (or mix in from the start with the "Mix in starter cards" switch).
enum SpinTheBottleDeck {
    static let truths: [(id: String, text: String)] = [
        ("t01", "What's a song you secretly know every word to?"),
        ("t02", "What's the most embarrassing thing you've done to impress someone?"),
        ("t03", "What's the last lie you told, and who was it to?"),
        ("t04", "What's a habit you hope nobody here has noticed?"),
        ("t05", "What's the worst gift you ever pretended to love?"),
        ("t06", "What's your most irrational fear?"),
        ("t07", "What's the most trouble you got into as a kid?"),
        ("t08", "If you could swap lives with someone here for a day, who would it be?"),
        ("t09", "What's a movie everyone loves that you secretly can't stand?"),
        ("t10", "What's the strangest thing you've ever eaten?"),
        ("t11", "What's your guilty-pleasure show?"),
        ("t12", "Who was your first celebrity crush?"),
        ("t13", "What's something you believed for way too long?"),
        ("t14", "What's the most childish thing you still do?"),
        ("t15", "What's a compliment you still think about?"),
        ("t16", "Which app do you spend way too much time on?"),
        ("t17", "What's the worst haircut you've ever had?"),
        ("t18", "What would you do if you were invisible for an hour?"),
        ("t19", "Who here would last longest on a desert island, and who would go first?"),
        ("t20", "What tiny thing instantly puts you in a bad mood?"),
        ("t21", "Have you ever blamed someone else for something you did?"),
        ("t22", "What's the most spontaneous thing you've ever done?"),
        ("t23", "What's a skill you pretend to have?"),
        ("t24", "What's the best excuse you've used to leave a party early?"),
        ("t25", "What was your first impression of the person on your left?"),
        ("t26", "What's the most awkward date you've been on?"),
        ("t27", "What's a text you regret sending?"),
        ("t28", "What's one thing you've never told your parents?"),
        ("t29", "What's the weirdest dream you remember?"),
        ("t30", "If your life had a theme song, what would it be?"),
    ]

    static let dares: [(id: String, text: String)] = [
        ("d01", "Talk in a movie-trailer voice until your next turn."),
        ("d02", "Let the player on your right give you a nickname for the rest of the game."),
        ("d03", "Do an impression of someone in this room until they guess who it is."),
        ("d04", "Sing the chorus of the last song you listened to."),
        ("d05", "Speak only in questions until your next turn."),
        ("d06", "Show everyone your favorite photo from this month."),
        ("d07", "Do ten jumping jacks while counting like a sports commentator."),
        ("d08", "Hold a plank while everyone counts down from 20."),
        ("d09", "Tell a joke. If nobody laughs, tell another one."),
        ("d10", "Act out your morning routine in 30 seconds, without words."),
        ("d11", "Give a dramatic weather report for this room."),
        ("d12", "Swap seats with any player you like."),
        ("d13", "Narrate the next 30 seconds like a nature documentary."),
        ("d14", "Balance something small on your head for 15 seconds."),
        ("d15", "Give every player a one-sentence compliment."),
        ("d16", "Do your best robot dance for 15 seconds."),
        ("d17", "Invent a secret handshake with the player across from you."),
        ("d18", "Say the alphabet backwards as fast as you can."),
        ("d19", "Describe the player on your left as a dish on a fancy menu."),
        ("d20", "Pretend to be a waiter and take everyone's order."),
        ("d21", "Make up a four-line poem about the bottle."),
        ("d22", "Talk like a pirate until your next turn."),
        ("d23", "Keep a straight face for 30 seconds while everyone tries to make you laugh."),
        ("d24", "Do a slow-motion runway walk across the room."),
        ("d25", "Send a kind message to a friend who isn't here."),
        ("d26", "Hum a song until someone guesses it."),
        ("d27", "Freeze like a statue whenever someone says your name, until your next turn."),
        ("d28", "Do your best impression of a famous movie villain."),
        ("d29", "Let the group pick a pose for you to hold until the next spin."),
        ("d30", "Speak in rhyme until your next turn."),
    ]

    static let all: [SpinTheBottleCard] =
        truths.map { SpinTheBottleCard(id: $0.id, kind: .truth, text: $0.text, author: nil) } +
        dares.map { SpinTheBottleCard(id: $0.id, kind: .dare, text: $0.text, author: nil) }

    static func cards(_ kind: SpinTheBottleKind) -> [SpinTheBottleCard] { all.filter { $0.kind == kind } }
}
