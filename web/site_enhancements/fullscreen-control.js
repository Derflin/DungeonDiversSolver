
(() => {
    "use strict";

    // Display-width threshold, not browser-window width.
    const COMPACT_CANVAS_WIDTH = 640;

    function initializeFullscreenControl() {
        const canvas = document.querySelector("#canvas") || document.querySelector("canvas");
        if (!canvas) {
            console.warn("[DDS fullscreen] Game canvas not found; responsive control skipped.");
            return;
        }

        // The website already owns the fullscreen button and its click handler.
        // Prefer known selectors, but support a plain, text-labeled <button>.
        const selector = [
            "#fullscreen-button",
            "#fullscreen-btn",
            "#fullscreen-toggle",
            "[data-action='fullscreen']"
        ];
        let button = null;
        for (const candidate of selector) {
            const element = document.querySelector(candidate);
            if (element && element.tagName === "BUTTON") {
                button = element;
                break;
            }
        }
        if (!button) {
            button = Array.from(document.querySelectorAll("button")).find((element) => {
                const label = (element.textContent || element.getAttribute("aria-label") || "").trim();
                return /^(?:(?:enter|exit)\s+)?fullscreen$/i.test(label)
                    || /^windowed$/i.test(label);
            });
        }
        if (!button) {
            console.warn("[DDS fullscreen] Existing fullscreen button not found; check generated HTML.");
            return;
        }

        button.dataset.ddsFullscreenControl = "true";

        function gameIsFullscreen() {
            const element = document.fullscreenElement;
            return Boolean(element && (element === canvas || element.contains(canvas)));
        }

        function refreshButtonState() {
            const fullscreen = gameIsFullscreen();
            button.dataset.ddsFullscreenActive = String(fullscreen);
            const label = fullscreen ? "Exit fullscreen" : "Enter fullscreen";
            button.setAttribute("aria-label", label);
            button.setAttribute("title", label);
        }

        function refreshCompactState() {
            const width = canvas.getBoundingClientRect().width;
            button.dataset.ddsCompact = String(width > 0 && width <= COMPACT_CANVAS_WIDTH);
        }

        const observer = new ResizeObserver(refreshCompactState);
        observer.observe(canvas);
        window.addEventListener("resize", refreshCompactState);
        document.addEventListener("fullscreenchange", () => {
            refreshButtonState();
            refreshCompactState();
        });

        refreshButtonState();
        refreshCompactState();
    }

    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", initializeFullscreenControl, { once: true });
    } else {
        initializeFullscreenControl();
    }
})();
