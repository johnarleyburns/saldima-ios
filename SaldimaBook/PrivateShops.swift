// SPDX-License-Identifier: AGPL-3.0-only

/// Names that a business rarely pays. It is only a reason to ask: a holiday flat needs a film service, and a restaurant a grocery store.
enum PrivateShops {
    static func has(_ words: String) -> Bool {
        let text = " " + String(words.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ") + " "
        return names.contains { text.contains(" " + $0 + " ") }
    }

    /// Whole words, in small letters and without accents. Films and games, food for the home, health and looks, clothes, pets, children, going out.
    private static let names: [String] = """
        netflix, hulu, disney plus, disneyplus, hbo max, paramount plus, peacock tv, crunchyroll, spotify, pandora, siriusxm, sirius xm, audible, kindle, twitch, \
        playstation, nintendo, xbox, steam games, steampowered, roblox, epic games, blizzard entertainment, \
        kroger, safeway, publix, h e b, heb, trader joe s, trader joes, whole foods, wholefds, aldi, lidl, wegmans, food lion, winn dixie, albertsons, sprouts farmers, \
        instacart, tesco, sainsbury s, sainsburys, asda, morrisons, waitrose, rewe, edeka, kaufland, netto marken, penny markt, carrefour, auchan, leclerc, intermarche, \
        monoprix, mercadona, esselunga, conad, albert heijn, jumbo supermarkt, migros, biedronka, woolworths, coles supermarkets, loblaws, \
        cvs, walgreens, rite aid, boots pharmacy, rossmann, dm drogerie, pharmacy, apotheke, pharmacie, farmacia, apotek, apteka, \
        planet fitness, la fitness, anytime fitness, equinox, orangetheory, crossfit, mcfit, basic fit, peloton, gym membership, \
        sephora, ulta, hair salon, nail salon, barber, barbershop, friseur, coiffeur, peluqueria, parrucchiere, \
        zara, old navy, victoria s secret, victorias secret, forever 21, tj maxx, tjmaxx, marshalls, ross stores, foot locker, zalando, shein, primark, asos, \
        petsmart, petco, chewy, chewy com, fressnapf, veterinary, veterinarian, tierarzt, animal hospital, \
        toys r us, lego, build a bear, carter s, daycare, child care, childcare, kindergarten, summer camp, \
        amc theatres, amc theaters, regal cinemas, cinemark, cineplex, ticketmaster, stubhub, six flags, disneyland, disney world, seaworld, \
        tinder, bumble, match com, eharmony, liquor, casino, draftkings, fanduel, lottery, lotto
        """.split(separator: ",").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
