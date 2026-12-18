// The selection bar of the Reader tab, in the editor. Ported from
// Sources/Piper/Resources/reader.html. A highlight goes into the file. Capture
// saves the selected text as a note in Piper.

import type { Node as PMNode } from "@tiptap/pm/model";
import type { EditorState } from "@tiptap/pm/state";
import type { Editor } from "@tiptap/core";
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { type Anchor, send } from "./bridge";

/** A run of the text of a block. A gap separates two paragraphs of one block, or stands for a line break. */
type Segment = { pos: number; text: string; gap: boolean };

/** One block of the text, for the anchor of a selection. */
type TextBlock = { kind: string; text: string; segments: Segment[] };

const LISTS = new Set(["bulletList", "orderedList"]);
const MEDIA = new Set(["image", "embed"]);
const WHOLE = new Set(["blockquote", "table", "footnoteDefinition"]);

function collect(node: PMNode, pos: number, separator: string, segments: Segment[]) {
	if (node.isTextblock) {
		if (segments.length > 0) segments.push({ pos: pos + 1, text: separator, gap: true });
		node.forEach((child, offset) => {
			if (child.isText && child.text) segments.push({ pos: pos + 1 + offset, text: child.text, gap: false });
			else if (child.type.name === "hardBreak") segments.push({ pos: pos + 1 + offset, text: " ", gap: true });
		});
		return;
	}
	node.forEach((child, offset) => collect(child, pos + 1 + offset, separator, segments));
}

/**
 * The text blocks of a document in order, with the rule of `WikiMarkdown.parse`:
 * one block for each heading, paragraph, code block, list item, quote, table,
 * footnote, image, and embed. A list item does not hold its nested list. A
 * block with no text is left out, except an image or an embed, which has
 * Markdown text in Swift.
 */
export function textBlocks(doc: PMNode): TextBlock[] {
	const blocks: TextBlock[] = [];
	const add = (kind: string, segments: Segment[]) => {
		const text = segments.map((segment) => segment.text).join("");
		if (text.trim() || MEDIA.has(kind)) blocks.push({ kind, text, segments });
	};
	const walk = (node: PMNode, pos: number) => {
		let previous = "";
		node.forEach((child, offset) => {
			const at = pos + offset;
			const name = child.type.name;
			if (LISTS.has(name)) {
				walk(child, at + 1);
			} else if (name === "listItem") {
				const own: Segment[] = [];
				const nested: [PMNode, number][] = [];
				child.forEach((part, partOffset) => {
					if (LISTS.has(part.type.name)) nested.push([part, at + 1 + partOffset]);
					else collect(part, at + 1 + partOffset, " ", own);
				});
				add(name, own);
				for (const [list, listPos] of nested) walk(list, listPos + 1);
			} else if (WHOLE.has(name)) {
				const segments: Segment[] = [];
				collect(child, at, "\n", segments);
				const last = blocks.at(-1);
				// Swift joins a quote to the quote before it.
				if (name === "blockquote" && previous === name && last?.kind === name && segments.length > 0) {
					last.segments.push({ pos: segments[0].pos, text: "\n", gap: true }, ...segments);
					last.text = last.segments.map((segment) => segment.text).join("");
				} else {
					add(name, segments);
				}
			} else if (child.isTextblock) {
				const segments: Segment[] = [];
				collect(child, at, " ", segments);
				add(name, segments);
			} else if (MEDIA.has(name)) {
				add(name, []);
			} else if (!child.isLeaf) {
				walk(child, at + 1);
			}
			previous = name;
		});
	};
	walk(doc, 0);
	return blocks;
}

function offsetOf(block: TextBlock, pos: number) {
	let offset = 0;
	for (const segment of block.segments) {
		if (pos < segment.pos) return offset;
		if (!segment.gap && pos <= segment.pos + segment.text.length) return offset + pos - segment.pos;
		offset += segment.text.length;
	}
	return offset;
}

function end(block: TextBlock) {
	const last = block.segments.at(-1);
	return last ? last.pos + (last.gap ? 0 : last.text.length) : -1;
}

/** The quote, the block, and the offset of the selection, clipped to its first block. */
export function selectedAnchor(state: EditorState): Anchor | null {
	const { from, to, empty } = state.selection;
	if (empty) return null;
	const blocks = textBlocks(state.doc);
	const block = blocks.findIndex((item) => end(item) > from);
	if (block < 0) return null;
	const item = blocks[block];
	const start = offsetOf(item, from);
	const raw = item.text.slice(start, offsetOf(item, to));
	const quote = raw.trim();
	if (!quote) return null;
	return { quote, block, offset: start + raw.length - raw.trimStart().length };
}

export function ReaderLayer({
	editor,
	viewport,
	editable,
}: {
	editor: Editor | null;
	viewport: HTMLDivElement | null;
	editable: boolean;
}) {
	if (!editor || !viewport) return null;
	return createPortal(<SelectionBar editor={editor} viewport={viewport} editable={editable} />, viewport);
}

function SelectionBar({ editor, viewport, editable }: { editor: Editor; viewport: HTMLDivElement; editable: boolean }) {
	const [place, setPlace] = useState<{ left: number; top: number } | null>(null);
	const barRef = useRef<HTMLDivElement | null>(null);

	useEffect(() => {
		const show = () => {
			window.setTimeout(() => {
				if (editor.isDestroyed || !selectedAnchor(editor.state)) {
					setPlace(null);
					return;
				}
				const { from, to } = editor.state.selection;
				const start = editor.view.coordsAtPos(from);
				const end = editor.view.coordsAtPos(to);
				const box = viewport.getBoundingClientRect();
				const width = barRef.current?.offsetWidth ?? 420;
				const middle = (start.left + (start.top === end.top ? end.left : start.left)) / 2 - box.left;
				setPlace({
					left: Math.max(8, Math.min(middle - width / 2, viewport.clientWidth - width - 8)),
					top: Math.max(start.top - box.top + viewport.scrollTop - 44, viewport.scrollTop + 4),
				});
			});
		};
		const hide = () => {
			if (editor.state.selection.empty) setPlace(null);
		};
		const shifted = (event: KeyboardEvent) => {
			if (event.shiftKey) show();
		};
		const dom = editor.view.dom;
		dom.addEventListener("mouseup", show);
		dom.addEventListener("keyup", shifted);
		editor.on("selectionUpdate", hide);
		return () => {
			dom.removeEventListener("mouseup", show);
			dom.removeEventListener("keyup", shifted);
			editor.off("selectionUpdate", hide);
		};
	}, [editor, viewport]);

	const close = () => setPlace(null);

	const capture = () => {
		const anchor = selectedAnchor(editor.state);
		if (!anchor) return close();
		void send({ action: "capture", text: anchor.quote });
		collapse();
		close();
	};

	const highlight = (color: string) => {
		const active = editor.getAttributes("highlight").color;
		if (active === color) editor.chain().focus().unsetMark("highlight").run();
		else editor.chain().focus().setMark("highlight", { color }).run();
		collapse();
		close();
	};

	const collapse = () => {
		const { to } = editor.state.selection;
		editor.chain().setTextSelection(to).run();
	};

	if (!place) return null;
	return (
		<div
			ref={barRef}
			className="piper-selbar"
			style={{ left: place.left, top: place.top }}
			onMouseDown={(event) => event.preventDefault()}
		>
			{editable && (
				<button type="button" onClick={() => highlight("yellow")}>
					Highlight
				</button>
			)}
			<button type="button" onClick={capture}>
				Capture
			</button>
			{editable && (
				<>
					<span className="div" />
					<button type="button" className="fmt" title="Bold" onClick={() => editor.chain().focus().toggleBold().run()}>
						<b>B</b>
					</button>
					<button type="button" className="fmt" title="Italic" onClick={() => editor.chain().focus().toggleItalic().run()}>
						<i>I</i>
					</button>
					<button
						type="button"
						className="fmt"
						title="Link"
						onClick={() => {
							close();
							editor.commands.focus();
							editor.commands.toggleLinkAtSelection();
						}}
					>
						Link
					</button>
				</>
			)}
		</div>
	);
}
