import Image from "next/image";

import type { DevicePlatform } from "@/components/platform-icon";

/** Original PNG illustrations for the device form factor in the install list. */
export function DeviceArtwork({ platform }: { platform: DevicePlatform }) {
  const phone = platform === "android" || platform === "ios";
  return (
    <span
      className="grid size-14 shrink-0 place-items-center overflow-hidden rounded-[12px] bg-surface-alt ring-1 ring-line"
      aria-hidden
    >
      <Image
        src={phone ? "/devices/phone.png" : "/devices/computer.png"}
        alt=""
        width={52}
        height={52}
        className="size-12 object-contain"
      />
    </span>
  );
}
