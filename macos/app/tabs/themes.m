// themes.m — Themes tab view, theme palettes, applyMacTheme, theme
// swatches/cards, and the theme definition accessors.
#import "../appdelegate.h"

// Theme definitions: single definition site for the palette order, the
// palette dictionary, and the swatch image cache. +initialize (in app.m)
// calls MacSideLoadThemeDefinitions() to preserve the original timing, and
// the accessors below load lazily if they are ever reached first.
static NSArray<NSString *> *MacSideThemeOrder;
static NSDictionary<NSString *, NSDictionary *> *MacSideThemes;
static NSMutableDictionary<NSString *, NSImage *> *MacSideSwatchCache;

void MacSideLoadThemeDefinitions(void) {
    if (MacSideThemes) {
        return;
    }
    MacSideThemeOrder = @[
        @"standard", @"oled", @"contrast", @"ocean", @"sunset", @"forest",
        @"violet", @"dracula", @"nord", @"solarized", @"gruvbox",
        @"catppuccin", @"tokyonight", @"light"
    ];
    MacSideThemes = @{
        @"standard": @{
            @"label": @"Standard", @"dark": @YES,
            @"bg": @"#111820", @"surface": @"#1a232f", @"control": @"#24344a",
            @"accent": @"#6ee7b7", @"text": @"#e9f0f8", @"muted": @"#94a8bd",
            @"line": @"#4d6f96"
        },
        @"oled": @{
            @"label": @"OLED", @"dark": @YES,
            @"bg": @"#000000", @"surface": @"#0a0d0b", @"control": @"#1a201d",
            @"accent": @"#66ffc2", @"text": @"#f2fff9", @"muted": @"#8aa398",
            @"line": @"#557a68"
        },
        @"contrast": @{
            @"label": @"Contrast", @"dark": @YES,
            @"bg": @"#000000", @"surface": @"#0a0a02", @"control": @"#1f1f00",
            @"accent": @"#ffff4d", @"text": @"#ffffff", @"muted": @"#e6e6e6",
            @"line": @"#8a8a00"
        },
        @"ocean": @{
            @"label": @"Ocean", @"dark": @YES,
            @"bg": @"#07111c", @"surface": @"#0e2336", @"control": @"#173d5c",
            @"accent": @"#55c9ff", @"text": @"#e7f6ff", @"muted": @"#8fb7d4",
            @"line": @"#3d739e"
        },
        @"sunset": @{
            @"label": @"Sunset", @"dark": @YES,
            @"bg": @"#1a0d13", @"surface": @"#2d1723", @"control": @"#4a2436",
            @"accent": @"#ffa46b", @"text": @"#fff0e8", @"muted": @"#d9a9b2",
            @"line": @"#8a5a70"
        },
        @"forest": @{
            @"label": @"Forest", @"dark": @YES,
            @"bg": @"#08150f", @"surface": @"#11281c", @"control": @"#1b3f2a",
            @"accent": @"#8ee58f", @"text": @"#eaffea", @"muted": @"#9fcaab",
            @"line": @"#478156"
        },
        @"violet": @{
            @"label": @"Violet", @"dark": @YES,
            @"bg": @"#120c26", @"surface": @"#1f1845", @"control": @"#2f2364",
            @"accent": @"#a78bfa", @"text": @"#ece9ff", @"muted": @"#a79fd1",
            @"line": @"#6658ad"
        },
        @"dracula": @{
            @"label": @"Dracula", @"dark": @YES,
            @"bg": @"#262733", @"surface": @"#343746", @"control": @"#44475e",
            @"accent": @"#ff79c6", @"text": @"#f2f2f2", @"muted": @"#b8b9c9",
            @"line": @"#7583b8"
        },
        @"nord": @{
            @"label": @"Nord", @"dark": @YES,
            @"bg": @"#2e3440", @"surface": @"#3b4252", @"control": @"#434c5e",
            @"accent": @"#88c0d0", @"text": @"#eceff4", @"muted": @"#c6d2e4",
            @"line": @"#7587a3"
        },
        @"solarized": @{
            @"label": @"Solarized", @"dark": @YES,
            @"bg": @"#002b36", @"surface": @"#073642", @"control": @"#0d4457",
            @"accent": @"#268bd2", @"text": @"#b3c9cd", @"muted": @"#a7b8b8",
            @"line": @"#1d7f9c"
        },
        @"gruvbox": @{
            @"label": @"Gruvbox", @"dark": @YES,
            @"bg": @"#282828", @"surface": @"#32302f", @"control": @"#443f3a",
            @"accent": @"#fabd2f", @"text": @"#ebdbb2", @"muted": @"#bdae93",
            @"line": @"#8a7a68"
        },
        @"catppuccin": @{
            @"label": @"Catppuccin", @"dark": @YES,
            @"bg": @"#1e1e2e", @"surface": @"#313244", @"control": @"#45475a",
            @"accent": @"#cba6f7", @"text": @"#cdd6f4", @"muted": @"#bcc3da",
            @"line": @"#7d839e"
        },
        @"tokyonight": @{
            @"label": @"Tokyo Night", @"dark": @YES,
            @"bg": @"#1a1b26", @"surface": @"#24283b", @"control": @"#2f334d",
            @"accent": @"#7aa2f7", @"text": @"#c0caf5", @"muted": @"#9aa5ce",
            @"line": @"#6b739c"
        },
        // A light palette. It forces the Aqua appearance (see applyMacTheme)
        // so system-colored surfaces (tab strip, table cells, guide text,
        // placeholders) stay legible instead of flipping with a dark system.
        @"light": @{
            @"label": @"Light (for weirdos)", @"dark": @NO,
            @"bg": @"#f2f4f7", @"surface": @"#ffffff", @"control": @"#e6ebf2",
            @"accent": @"#0a7d5a", @"text": @"#14202c", @"muted": @"#5b6b7c",
            @"line": @"#93a9bf"
        }
    };
    MacSideSwatchCache = [NSMutableDictionary dictionary];
}

NSArray<NSString *> *MacSideThemeOrderList(void) {
    MacSideLoadThemeDefinitions();
    return MacSideThemeOrder;
}

NSDictionary<NSString *, NSDictionary *> *MacSideThemesDictionary(void) {
    MacSideLoadThemeDefinitions();
    return MacSideThemes;
}

NSMutableDictionary<NSString *, NSImage *> *MacSideSwatchCacheDictionary(void) {
    MacSideLoadThemeDefinitions();
    return MacSideSwatchCache;
}
