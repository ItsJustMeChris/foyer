import { describe,expect,it } from "vitest";
import { blocks,guideStart,viewport } from "./layout.ts";
import { current, PAGE } from "./api.ts";

describe("Live TV viewport", () => {
  for (const layout of ["cards", "guide", "drawer"] as const) {
    for (const width of [360, 630, 1320, 2560]) {
      it("can reach row 30,000 without mounting the whole list in " + layout + " at " + width + "px", () => {
        const h = 730;
        const {columns, row} = viewport(layout,width,h,0);
        const max = Math.ceil(30_000 / columns) * row - h;
        for (const y of [0, 64*row+80, max]) {
          const {from, to} = viewport(layout,width,h,y);
          expect(from).toBeLessThanOrEqual(Math.floor(y / row) * columns);
          expect(to).toBeGreaterThanOrEqual(Math.ceil((y+h) / row) * columns);
          expect(to - from).toBeLessThanOrEqual(PAGE);
        }
        expect(viewport(layout,width,h,max).to).toBeGreaterThanOrEqual(30_000);
      });
    }
  }
  it("locates the current local hour without assuming a whole-hour UTC offset", () => {
    const now = new Date(2026,11,30,20,31,12,240);
    expect(guideStart(now.getTime()/1000)).toBe(new Date(2026,11,30,20).getTime()/1000);
  });
  it("clips partial programmes and leaves schedule gaps empty", () => {
    const a = {start: 0, end: 1800, title:"A"}, b = {start:3600,end:7200,title:"B"};
    expect(blocks([a,b],900,1)).toEqual([{programme:a,left:0,width:25},{programme:b,left:75,width:25}]);
    expect(current([a,b],1800)).toBeUndefined();
    expect(current([a,b],3600)).toEqual(b);
    expect(blocks([a,b],7200,1)).toHaveLength(0);
  });
});
