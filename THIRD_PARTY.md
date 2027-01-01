# Third-party code

`toolsx` is MIT ([LICENSE](LICENSE)). This file lists what comes from other
projects.

## The docs pages

The files in `src/docs/app/` are built from `web/`. The program holds them. They
have code and fonts of other projects:

- [React](https://react.dev/), MIT
- [react-markdown](https://github.com/remarkjs/react-markdown) and
  [remark-gfm](https://github.com/remarkjs/remark-gfm), with the packages of
  [unified](https://unifiedjs.com/) that they use, MIT
- [WebTUI](https://github.com/webtui/webtui) box borders, MIT
- The Dither background of [React Bits](https://www.reactbits.dev/backgrounds/dither),
  MIT with the Commons Clause: it can be part of a product, but it cannot be sold
  as a component
- [Radix](https://www.radix-ui.com/) Dialog and Tabs, MIT
- [Motion](https://motion.dev/) for animation, MIT
- [xterm.js](https://xtermjs.org/) with its fit and WebGL parts, the terminal, MIT
- The Sheet and Tabs parts follow [shadcn/ui](https://ui.shadcn.com/), MIT
- [Tailwind CSS](https://tailwindcss.com/), MIT
- [Inter](https://rsms.me/inter/) and
  [Martian Mono](https://github.com/evilmartians/mono) with the symbols of [Nerd Fonts](https://www.nerdfonts.com), SIL Open Font License 1.1. Each symbol
  set of Nerd Fonts has its own free license

[LICENSES.txt](src/docs/app/LICENSES.txt) has the license text of each package.
`bun run build` writes it.
