// The Sheet of shadcn/ui, on Radix. It is not modal: the page beside it still
// works, and a click there does not close it.

import * as Dialog from "@radix-ui/react-dialog";

type Props = { title: string; onClose: () => void; children: React.ReactNode };

export function Sheet({ title, onClose, children }: Props) {
	return (
		<Dialog.Root open modal={false} onOpenChange={(open) => open || onClose()}>
			<Dialog.Content
				aria-describedby={undefined}
				onInteractOutside={(event) => event.preventDefault()}
				className="sheet fixed bottom-0 right-0 top-14 z-20 w-full overflow-y-auto overscroll-contain border-l border-line bg-surface shadow-2xl sm:w-(--sheet)"
			>
				<Dialog.Title className="sr-only">{title}</Dialog.Title>
				{children}
			</Dialog.Content>
		</Dialog.Root>
	);
}
