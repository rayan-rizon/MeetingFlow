import type { ComponentProps } from "react";
export default function Image({ fill, priority, unoptimized, ...props }: ComponentProps<"img"> & { fill?: boolean; priority?: boolean; unoptimized?: boolean }) {
  void fill; void priority; void unoptimized;
  // eslint-disable-next-line @next/next/no-img-element -- Test boundary for server rendering without the Next image runtime.
  return <img alt="" {...props} />;
}
