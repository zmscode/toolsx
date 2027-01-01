// The Tabs of shadcn/ui, on Radix.

import * as Primitive from "@radix-ui/react-tabs";

export const Tabs = Primitive.Root;
export const TabsContent = Primitive.Content;

export function TabsList(props: Primitive.TabsListProps) {
	return <Primitive.List className="tabs" {...props} />;
}

export function TabsTrigger(props: Primitive.TabsTriggerProps) {
	return <Primitive.Trigger className="tab" {...props} />;
}
