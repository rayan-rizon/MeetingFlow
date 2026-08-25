import sharp from '../web/node_modules/sharp/dist/index.cjs';
import { writeFile } from 'node:fs/promises';

const input = process.argv[2] ?? 'icon.svg';
const output = process.argv[3] ?? '/tmp/meeting-flow-traced.svg';

const { data, info } = await sharp(input)
  .ensureAlpha()
  .raw()
  .toBuffer({ resolveWithObject: true });

const { width, height, channels } = info;
const pixel = (x, y) => {
  const offset = (y * width + x) * channels;
  return {
    r: data[offset],
    g: data[offset + 1],
    b: data[offset + 2],
    a: data[offset + 3],
  };
};

const contour = (predicate) => {
  const inside = (x, y) => predicate(pixel(x, y));
  const segments = [];
  const adjacency = new Map();
  const edgePoint = (x, y, edge) => {
    const points = [
      [x + 0.5, y],
      [x + 1, y + 0.5],
      [x + 0.5, y + 1],
      [x, y + 0.5],
    ];
    return points[edge];
  };
  const key = ([x, y]) => `${x},${y}`;
  const add = (x, y, a, b) => {
    const first = edgePoint(x, y, a);
    const second = edgePoint(x, y, b);
    const index = segments.push([first, second]) - 1;
    for (const point of [first, second]) {
      const pointKey = key(point);
      const linked = adjacency.get(pointKey) ?? [];
      linked.push(index);
      adjacency.set(pointKey, linked);
    }
  };
  const table = {
    1: [[0, 3]], 2: [[0, 1]], 3: [[3, 1]], 4: [[1, 2]],
    5: [[0, 3], [1, 2]], 6: [[0, 2]], 7: [[3, 2]], 8: [[2, 3]],
    9: [[0, 2]], 10: [[0, 1], [2, 3]], 11: [[1, 2]], 12: [[3, 1]],
    13: [[0, 1]], 14: [[0, 3]],
  };

  for (let y = 0; y < height - 1; y += 1) {
    for (let x = 0; x < width - 1; x += 1) {
      const mask = (inside(x, y) ? 1 : 0)
        | (inside(x + 1, y) ? 2 : 0)
        | (inside(x + 1, y + 1) ? 4 : 0)
        | (inside(x, y + 1) ? 8 : 0);
      for (const [a, b] of table[mask] ?? []) add(x, y, a, b);
    }
  }

  const contours = [];
  const visited = new Set();
  for (let startIndex = 0; startIndex < segments.length; startIndex += 1) {
    if (visited.has(startIndex)) continue;
    const start = segments[startIndex][0];
    let currentIndex = startIndex;
    let currentPoint = start;
    const points = [start];

    while (true) {
      visited.add(currentIndex);
      const segment = segments[currentIndex];
      const nextPoint = key(segment[0]) === key(currentPoint) ? segment[1] : segment[0];
      points.push(nextPoint);
      if (key(nextPoint) === key(start)) break;
      const nextSegment = (adjacency.get(key(nextPoint)) ?? [])
        .find((candidate) => !visited.has(candidate));
      if (nextSegment === undefined) break;
      currentIndex = nextSegment;
      currentPoint = nextPoint;
    }

    if (points.length > 4 && key(points.at(-1)) === key(start)) contours.push(points.slice(0, -1));
  }
  return contours;
};

const simplify = (points, tolerance = 1.25) => {
  const squaredTolerance = tolerance ** 2;
  const distanceSquared = (point, start, end) => {
    let x = start[0];
    let y = start[1];
    let dx = end[0] - x;
    let dy = end[1] - y;
    if (dx !== 0 || dy !== 0) {
      const t = ((point[0] - x) * dx + (point[1] - y) * dy) / (dx * dx + dy * dy);
      if (t > 1) { x = end[0]; y = end[1]; }
      else if (t > 0) { x += dx * t; y += dy * t; }
    }
    dx = point[0] - x;
    dy = point[1] - y;
    return dx * dx + dy * dy;
  };
  const simplifyOpen = (values) => {
    if (values.length <= 2) return values;
    let maxDistance = squaredTolerance;
    let index = 0;
    const last = values.length - 1;
    for (let i = 1; i < last; i += 1) {
      const distance = distanceSquared(values[i], values[0], values[last]);
      if (distance > maxDistance) { index = i; maxDistance = distance; }
    }
    if (index === 0) return [values[0], values[last]];
    return [
      ...simplifyOpen(values.slice(0, index + 1)).slice(0, -1),
      ...simplifyOpen(values.slice(index)),
    ];
  };
  const closed = [...points, points[0]];
  return simplifyOpen(closed).slice(0, -1);
};

const toPath = (points) => {
  const simplified = simplify(points);
  return `M${simplified.map(([x, y]) => `${x.toFixed(1)} ${y.toFixed(1)}`).join('L')}Z`;
};

const alphaContours = contour(({ a }) => a > 20);
const orangeContourArea = (points) => Math.abs(points.reduce((sum, [x, y], index) => {
  const [nextX, nextY] = points[(index + 1) % points.length];
  return sum + x * nextY - nextX * y;
}, 0)) / 2;
const orangeContours = contour(({ r, g, b, a }) => a > 20 && r > 150 && g > 40 && g < r * 0.75 && b < g + 5)
  .filter((points) => orangeContourArea(points) > 25);
const svg = `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="735" height="735" viewBox="0 0 735 735" role="img" aria-labelledby="title desc">
  <title id="title">Meeting Flow</title>
  <desc id="desc">A friendly robot with a camera and flowing signal wave.</desc>
  <path fill="#07070A" d="${alphaContours.map(toPath).join(' ')}"/>
  <path fill="#FF5500" fill-rule="evenodd" d="${orangeContours.map(toPath).join(' ')}"/>
</svg>
`;
await writeFile(output, svg);
console.log(JSON.stringify({ input, output, width, height, alphaContours: alphaContours.length, orangeContours: orangeContours.length }));
