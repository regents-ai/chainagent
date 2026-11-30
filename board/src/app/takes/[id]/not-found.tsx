import Link from "next/link";
import { ArrowLeft, ShieldAlert } from "lucide-react";

export default function TakeNotFound() {
  return (
    <div className="surface-card max-w-lg mx-auto p-8 text-center space-y-4">
      <span className="inline-flex h-10 w-10 items-center justify-center rounded-full bg-[#f5f4f0] text-[#57534e]">
        <ShieldAlert className="h-5 w-5" aria-hidden="true" />
      </span>
      <div className="space-y-1.5">
        <h1 className="text-[19px] font-semibold text-[#171614]">
          Take not found or private
        </h1>
        <p className="text-[13.5px] leading-relaxed text-[#57534e]">
          This take does not exist or is still a private draft. Only published
          takes appear on the public read-only Board.
        </p>
      </div>
      <Link
        href="/board"
        className="inline-flex items-center gap-1.5 rounded-lg bg-[#0f766e] px-4 py-2 text-[13px] font-medium text-white hover:bg-[#115e59]"
      >
        <ArrowLeft className="h-4 w-4" aria-hidden="true" />
        <span>Return to Board</span>
      </Link>
    </div>
  );
}
