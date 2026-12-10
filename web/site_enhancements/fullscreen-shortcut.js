
(() => {
    "use strict";

    function initializeFullscreenShortcut() {
        const canvas = document.querySelector("#canvas") || document.querySelector("canvas");
        const button = document.querySelector('button[data-dds-fullscreen-control="true"]');
        if (!canvas || !button) {
            console.warn("[DDS fullscreen] Keyboard shortcut unavailable; check fullscreen-control.js initialization.");
            return;
        }

        function gameIsFullscreen() {
            const element = document.fullscreenElement;
            return Boolean(element && (element === canvas || element.contains(canvas)));
        }

        function isEditable(element) {
            return Boolean(element && element instanceof Element &&
                (element.closest("input, textarea, select, [contenteditable='true']")));
        }

        // Capture ahead of Godot's canvas handler. The existing button's click
        // listener remains the one responsible for the Fullscreen API call.
        window.addEventListener("keydown", (event) => {
            if (!event.altKey || event.ctrlKey || event.metaKey || event.shiftKey
                || event.repeat || event.isComposing || event.key !== "Enter") {
                return;
            }
            if (isEditable(event.target)) return;

            const focused = document.activeElement;
            const gameFocused = focused === canvas || canvas.contains(focused);
            const buttonFocused = focused === button;
            if (!gameFocused && !buttonFocused && !gameIsFullscreen()) return;

            event.preventDefault();
            event.stopImmediatePropagation();

            // Keep this synchronous within the real keydown gesture so the
            // existing handler can request fullscreen using user activation.
            button.click();
        }, { capture: true });
    }

    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", initializeFullscreenShortcut, { once: true });
    } else {
        initializeFullscreenShortcut();
    }
})();
