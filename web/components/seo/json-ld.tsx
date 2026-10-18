/**
 * Renders one or more schema.org graphs as `application/ld+json`.
 *
 * `<` is escaped so a string containing `</script>` can never close the tag
 * early; JSON.stringify alone does not do that.
 */
export function JsonLd({ graphs }: { graphs: readonly object[] }) {
  return (
    <>
      {graphs.map((graph, index) => (
        <script
          key={index}
          type="application/ld+json"
          suppressHydrationWarning
          dangerouslySetInnerHTML={{
            __html: JSON.stringify(graph).replace(/</g, "\\u003c"),
          }}
        />
      ))}
    </>
  );
}
