import { Editor } from "@tiptap/core";
import StarterKit from "@tiptap/starter-kit";
import { act, createElement } from "react";
import { createRoot } from "react-dom/client";
import { describe, it } from "vitest";
import { ReaderLayer } from "../src/ReaderLayer";

describe("ReaderLayer", () => {
	it("unmounts after its editor is destroyed", async () => {
		(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
		const editor = new Editor({ element: document.createElement("div"), extensions: [StarterKit] });
		const viewport = document.createElement("div");
		const root = createRoot(document.createElement("div"));
		await act(async () => root.render(createElement(ReaderLayer, { editor, viewport, editable: true })));
		editor.destroy();
		await act(async () => root.unmount());
	});
});
