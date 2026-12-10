
(() => {
    "use strict";

    function initializeFloatingToc() {
        // Reuse links from the README's real Table of Contents.
        const heading = Array.from(document.querySelectorAll("h1, h2, h3"))
            .find((element) => element.textContent.trim().toLowerCase() === "table of contents");
        if (!heading) return;

        let originalList = heading.nextElementSibling;
        while (originalList && !["UL", "OL", "NAV"].includes(originalList.tagName)) {
            if (/^H[1-6]$/.test(originalList.tagName)) return;
            originalList = originalList.nextElementSibling;
        }
        if (!originalList || !originalList.querySelector('a[href^="#"]')) return;

        const copy = originalList.cloneNode(true);
        copy.querySelectorAll("[id]").forEach((element) => element.removeAttribute("id"));
        const nav = document.createElement("nav");
        nav.className = "dds-toc-panel";
        nav.id = "dds-floating-toc-panel";
        nav.setAttribute("aria-label", "On this page");

        const header = document.createElement("div");
        header.className = "dds-toc-header";
        const title = document.createElement("strong");
        title.textContent = "On this page";
        const collapse = document.createElement("button");
        collapse.type = "button";
        collapse.className = "dds-toc-collapse";
        collapse.textContent = "Hide";
        collapse.setAttribute("aria-label", "Collapse page navigation");
        header.append(title, collapse);
        nav.append(header, copy);

        const open = document.createElement("button");
        open.type = "button";
        open.className = "dds-toc-open";
        open.textContent = "Contents";
        open.setAttribute("aria-controls", nav.id);
        open.setAttribute("aria-label", "Expand page navigation");

        const wrap = document.createElement("aside");
        wrap.className = "dds-floating-toc";
        wrap.dataset.visible = "false";
        wrap.append(open, nav);
        document.body.append(wrap);

        let collapsed = window.matchMedia("(max-width: 1400px)").matches;
        function setCollapsed(value) {
            collapsed = value;
            nav.hidden = collapsed;
            open.hidden = !collapsed;
            open.setAttribute("aria-expanded", String(!collapsed));
            wrap.dataset.collapsed = String(collapsed);
        }
        setCollapsed(collapsed);
        collapse.addEventListener("click", () => {
            setCollapsed(true);
            open.focus();
        });
        open.addEventListener("click", () => {
            setCollapsed(false);
            collapse.focus();
        });

        const sentinel = document.createElement("span");
        sentinel.setAttribute("aria-hidden", "true");
        originalList.insertAdjacentElement("afterend", sentinel);
        const links = Array.from(copy.querySelectorAll('a[href^="#"]'));
        const sections = links.map((link) => {
            let id = link.getAttribute("href").slice(1);
            try { id = decodeURIComponent(id); } catch (_) { /* Keep original fragment. */ }
            return document.getElementById(id);
        });

        let scheduled = false;
        function refresh() {
            scheduled = false;
            // Do not cover Godot while the embedded game is fullscreen.
            const pastToc = sentinel.getBoundingClientRect().top < 0;
            wrap.dataset.visible = String(pastToc && !document.fullscreenElement);

            let activeIndex = -1;
            sections.forEach((section, index) => {
                if (section && section.getBoundingClientRect().top <= 110) activeIndex = index;
            });
            links.forEach((link, index) => {
                if (index === activeIndex) link.setAttribute("aria-current", "location");
                else link.removeAttribute("aria-current");
            });
        }
        function requestRefresh() {
            if (scheduled) return;
            scheduled = true;
            window.requestAnimationFrame(refresh);
        }
        window.addEventListener("scroll", requestRefresh, { passive: true });
        window.addEventListener("resize", requestRefresh);
        document.addEventListener("fullscreenchange", requestRefresh);
        requestRefresh();
    }

    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", initializeFloatingToc, { once: true });
    } else {
        initializeFloatingToc();
    }
})();
