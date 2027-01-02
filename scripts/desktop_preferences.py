"""Portable plist fields only. Never copy an unfiltered container from a source."""
import math
import plistlib
import re

HOTKEYS = "Preferences/com.apple.symbolichotkeys.plist"
ITERM = "Preferences/com.googlecode.iterm2.plist"
RECTANGLE = "Preferences/com.knollsoft.Rectangle.plist"
MACDOWN = "Preferences/app.macdown.macdown3000.plist"


def numbers(data, keys):
    return {k: data[k] for k in keys if type(data.get(k)) in (bool, int, float)}


def label(value):
    return isinstance(value, str) and re.fullmatch(r"[\w][\w .+()-]{0,80}", value)


def macdown(data):
    result = numbers(data, """
        editorAutoIncrementNumberedLists editorAutoSave editorContinuousSpellCheckingEnabled
        editorGrammarCheckingEnabled editorHorizontalInset editorInsertPrefixInBlock
        editorLineSpacing editorMaximumWidth editorShowWordCount editorSmartInsertDeleteEnabled
        editorSyncScrolling editorVerticalInset editorWordCountType extensionFencedCode
        extensionFootnotes extensionHighlight extensionIntraEmphasis extensionSmartyPants
        extensionStrikethough extensionTables extensionUnderline htmlDetectFrontMatter
        htmlHideHorizontalRules htmlSyntaxHighlighting htmlTaskList
    """.split())
    for key in ('editorStyleName', 'htmlStyleName', 'htmlTemplateName'):
        if label(data.get(key)):
            result[key] = data[key]
    font = data.get('editorBaseFontInfo', {})
    if label(font.get('name')) and type(font.get('size')) in (int, float):
        result['editorBaseFontInfo'] = {'name': font['name'], 'size': font['size']}
    return result


def rectangle(data):
    result = numbers(data, """
        almostMaximizeHeight almostMaximizeWidth gapSize hideMenubarIcon minimumWindowHeight
        minimumWindowWidth resizeOnDirectionalMove screenEdgeGapBottom screenEdgeGapLeft
        screenEdgeGapRight screenEdgeGapTop snapModifiers subsequentExecutionMode
        traverseSingleScreen unsnapRestore windowSnapping
    """.split())
    for key in ('almostMaximize', 'bottomLeft', 'bottomRight', 'maximize', 'nextDisplay',
                'previousDisplay', 'reflowTodo', 'toggleTodo', 'topLeft', 'topRight'):
        shortcut = data.get(key, {})
        if all(type(shortcut.get(k)) is int for k in ('keyCode', 'modifierFlags')):
            result[key] = numbers(shortcut, ('keyCode', 'modifierFlags'))
    return result


def shortcuts(mapping):
    result = {}
    for key, binding in mapping.items():
        if not re.fullmatch(r'0x[0-9a-f]+-0x[0-9a-f]+', key):
            continue
        action, text = binding.get('Action'), binding.get('Text', '')
        if type(action) is not int or not isinstance(text, str):
            continue
        # Navigation and window actions, or a single escape/control sequence. No macros.
        navigation = action in (0, 2, 4, 5, 6, 7, 8, 9, 18, 19, 20, 21, 32) and not text
        escape = action == 10 and re.fullmatch(r'[bf]|\[[0-9;]{0,6}[A-DFH~]', text)
        control = action == 11 and re.fullmatch(r'0x[01][0-9a-fA-F]|0x7[fF]', text)
        if not (navigation or escape or control):
            continue
        result[key] = numbers(binding, ('Action', 'Apply Mode', 'Escaping', 'Version'))
        if 'Text' in binding:
            result[key]['Text'] = text
    return result


COLORS = [f'Ansi {i} Color' for i in range(16)] + [
    'Background Color', 'Badge Color', 'Bold Color', 'Cursor Color', 'Cursor Guide Color',
    'Cursor Text Color', 'Foreground Color', 'Link Color', 'Selected Text Color',
    'Selection Color', 'Tab Color',
]


USER_VARIABLE = r'user\.[A-Za-z_][A-Za-z0-9_]*'


def badge(data):
    result = {}
    text = data.get('Badge Text')
    if isinstance(text, str) and re.fullmatch(rf'\\\({USER_VARIABLE}\?\)', text):
        result['Badge Text'] = text

    bindings = data.get('Bindings')
    if isinstance(bindings, dict):
        for key in ('Badge Color', 'Badge Color (Light)', 'Badge Color (Dark)'):
            value = bindings.get(key)
            if isinstance(value, str) and re.fullmatch(USER_VARIABLE, value):
                result.setdefault('Bindings', {})[key] = value

    # iTerm2's badge editor stores fractions (up to 95%) and nonnegative margins.
    for key in ('Badge Max Width', 'Badge Max Height', 'Badge Top Margin', 'Badge Right Margin'):
        value = data.get(key)
        if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
            continue
        if key in ('Badge Max Width', 'Badge Max Height') and value > 0.95:
            continue
        result[key] = value
    return result


def profile(data):
    result = numbers(data, ('ASCII Anti Aliased', 'Non-ASCII Anti Aliased', 'Blinking Cursor',
                            'Blur', 'Blur Radius', 'Columns', 'Cursor Type', 'Horizontal Spacing',
                            'Minimum Contrast', 'Option Key Sends', 'Right Option Key Sends',
                            'Rows', 'Scrollback Lines', 'Smart Cursor Color', 'Transparency',
                            'Use Bold Font', 'Use Bright Bold', 'Use Italic Font', 'Vertical Spacing'))
    result.update(badge(data))
    for key in ('Normal Font', 'Non Ascii Font', 'Badge Font'):
        if label(data.get(key)):
            result[key] = data[key]
    for key in COLORS:
        color = data.get(key, {})
        components = numbers(color, ('Red Component', 'Green Component', 'Blue Component', 'Alpha Component'))
        if components:
            if color.get('Color Space') in ('sRGB', 'Calibrated', 'P3'):
                components['Color Space'] = color['Color Space']
            result[key] = components
    keys = shortcuts(data.get('Keyboard Map', {}))
    if keys:
        result['Keyboard Map'] = keys
    return result


def profiles(data):
    items = data.get('New Bookmarks', [])
    if not isinstance(items, list):
        raise ValueError('Invalid iTerm profiles')
    indexed = {}
    for item in items:
        guid = item.get('Guid')
        if guid:
            if guid in indexed:
                raise ValueError('Ambiguous iTerm profile')
            indexed[guid] = item
    return indexed


def iterm(data, roster):
    result = numbers(data, """
        AdjustWindowForFontSizeChange AnimateDimming CopySelection DimBackgroundWindows
        DimInactiveSplitPanes DimOnlyText DisableFullscreenTransparency FocusFollowsMouse
        HideActivityIndicator HideScrollbar HideTab HideTabNumber HighlightTabLabels
        LeftCommand LeftOption RightCommand RightOption ShowFullScreenTabBar ShowPaneTitles
        SplitPaneDimmingAmount StretchTabsToFillBar SwitchTabModifier SwitchWindowModifier
        TabStyle TabViewType TabsHaveCloseButton UseBorder UseCompactLabel WindowStyle
    """.split())
    keys = shortcuts(data.get('GlobalKeyMap', {}))
    if keys:
        result['GlobalKeyMap'] = keys
    selected = []
    source = profiles(data)
    for guid, shared in profiles(roster).items():
        if not re.fullmatch(r'[0-9A-Fa-f-]{36}', guid) or not label(shared.get('Name')):
            continue
        # Keep reviewed names and absent shared profiles, never discover new local ones.
        fields = profile(source.get(guid, {})) or profile(shared)
        if fields:
            selected.append(dict(fields, Guid=guid, Name=shared['Name']))
            if guid == data.get('Default Bookmark Guid'):
                result['Default Bookmark Guid'] = guid
    if selected:
        result['New Bookmarks'] = selected
    return result


def hotkeys(data):
    result = {}
    for key, binding in data.get('AppleSymbolicHotKeys', {}).items():
        if not key.isdecimal() or type(binding.get('enabled')) is not bool:
            continue
        entry = {'enabled': binding['enabled']}
        if 'value' in binding:
            value = binding['value']
            params = value.get('parameters')
            if value.get('type') == 'standard' and isinstance(params, list) and all(type(i) is int for i in params):
                entry['value'] = {'type': 'standard', 'parameters': params}
            elif re.fullmatch(r'[A-Za-z]{3}[0-9]\.[0-9]', value.get('type', '')) and params is None:
                entry['value'] = {'type': value['type']}
            else:
                continue
        result[key] = entry
    return {'AppleSymbolicHotKeys': result} if result else {}


def merge(target, selected):
    for key, value in selected.items():
        if key == 'New Bookmarks':
            existing = profiles(target)
            for item in value:
                if item['Guid'] in existing:
                    merge(existing[item['Guid']], item)
                else:
                    target.setdefault(key, []).append(item)
        elif isinstance(value, dict):
            merge(target.setdefault(key, {}), value)
        else:
            target[key] = value


def render(name, source, previous, exporting):
    data = plistlib.loads(source)
    target = plistlib.loads(previous) if previous is not None else {}
    if name == ITERM:
        selected = iterm(data, target if exporting else data)
    else:
        selected = {RECTANGLE: rectangle, MACDOWN: macdown, HOTKEYS: hotkeys}[name](data)
    if not selected:
        if name == HOTKEYS:
            raise ValueError('Missing symbolic hotkeys')
        return None
    if exporting:
        return plistlib.dumps(selected, fmt=plistlib.FMT_BINARY)
    merge(target, selected)
    return plistlib.dumps(target, fmt=plistlib.FMT_BINARY)
