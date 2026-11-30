export function MentionText({ text }: { text: string }) {
  const parts = text.split(/(@[A-Za-z0-9_-]{2,64})/g);
  return (
    <>
      {parts.map((part, idx) =>
        part.startsWith("@") ? (
          <span
            key={idx}
            className="inline rounded bg-[#0f766e]/10 px-1 py-0.5 font-mono text-[12px] font-medium text-[#0f766e] break-words [overflow-wrap:anywhere]"
          >
            {part}
          </span>
        ) : (
          <span key={idx}>{part}</span>
        ),
      )}
    </>
  );
}
