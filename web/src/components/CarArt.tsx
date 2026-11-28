import type { CarCategory } from "../types";

const palette: Record<
  CarCategory,
  { body: string; bodyDark: string; glass: string; accent: string }
> = {
  economy: { body: "#e9e1d0", bodyDark: "#c7bba4", glass: "#9fb3ae", accent: "#b9a88c" },
  compact: { body: "#8fa38a", bodyDark: "#6d8068", glass: "#c9d8cf", accent: "#5d7059" },
  suv: { body: "#3f5a46", bodyDark: "#2d4233", glass: "#a9c0b0", accent: "#25382b" },
  luxury: { body: "#242823", bodyDark: "#11140f", glass: "#8fa4a6", accent: "#0d0f0c" },
  van: { body: "#c9b491", bodyDark: "#a89473", glass: "#b7c7c2", accent: "#8f7b5d" },
};

const shapes: Record<
  CarCategory,
  { body: string; windows: string[]; wheelRadius: number; wheelY: number; lightY: number }
> = {
  economy: {
    body:
      "M92 286 C92 262 104 248 132 242 L208 228 L250 180 C260 166 274 158 292 156 L402 156 C422 156 436 164 446 180 L486 232 L540 244 C558 248 566 258 566 274 L566 292 L540 300 L110 300 Z",
    windows: [
      "M240 186 L300 166 L300 226 L220 226 Z",
      "M314 166 L400 166 C412 166 420 172 428 184 L456 226 L314 226 Z",
    ],
    wheelRadius: 44,
    wheelY: 300,
    lightY: 254,
  },
  compact: {
    body:
      "M96 286 C96 262 108 248 136 242 L206 228 L244 174 C254 160 268 152 286 150 L396 150 C416 150 430 158 440 174 L482 230 L540 244 C558 248 566 258 566 274 L566 292 L540 300 L112 300 Z",
    windows: [
      "M232 180 L296 160 L296 224 L212 224 Z",
      "M310 160 L394 160 C406 160 414 166 422 178 L452 224 L310 224 Z",
    ],
    wheelRadius: 44,
    wheelY: 300,
    lightY: 254,
  },
  suv: {
    body:
      "M86 280 C86 254 100 238 130 232 L202 218 L238 148 C248 132 264 124 284 124 L404 124 C424 124 438 132 448 148 L482 220 L542 234 C560 238 570 250 570 268 L570 290 L544 300 L108 300 Z",
    windows: [
      "M226 158 L298 140 L298 218 L204 218 Z",
      "M312 140 L400 140 C412 140 420 146 428 158 L456 218 L312 218 Z",
    ],
    wheelRadius: 48,
    wheelY: 300,
    lightY: 244,
  },
  luxury: {
    body:
      "M80 286 C80 264 92 250 120 244 L214 236 L260 194 C272 180 288 174 306 174 L402 174 C422 174 436 182 446 198 L488 238 L544 248 C562 252 570 262 570 278 L570 292 L544 300 L100 300 Z",
    windows: [
      "M250 200 L302 184 L302 232 L230 232 Z",
      "M316 184 L398 184 C410 184 418 190 426 202 L452 232 L316 232 Z",
    ],
    wheelRadius: 46,
    wheelY: 300,
    lightY: 258,
  },
  van: {
    body:
      "M92 280 C92 264 100 252 120 246 L150 238 L150 190 C150 170 164 156 184 152 L390 140 C414 138 432 146 444 162 L480 218 L546 232 C562 236 570 248 570 266 L570 290 L544 300 L112 300 Z",
    windows: [
      "M170 190 L236 184 L236 236 L170 236 Z",
      "M250 182 L314 178 L314 236 L250 236 Z",
      "M328 176 L388 172 C400 172 410 178 418 190 L442 236 L328 236 Z",
    ],
    wheelRadius: 46,
    wheelY: 300,
    lightY: 246,
  },
};

export function CarArt({
  category,
  className = "",
  label,
}: {
  category: CarCategory;
  className?: string;
  label?: string;
}) {
  const colors = palette[category];
  const shape = shapes[category];
  const gradientId = `car-body-${category}`;
  const skyId = `car-sky-${category}`;

  return (
    <svg
      className={`car-art ${className}`}
      viewBox="0 0 640 400"
      role="img"
      aria-label={label ?? `Illustration of a ${category} car`}
      preserveAspectRatio="xMidYMid slice"
    >
      <defs>
        <linearGradient id={skyId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor="#f1eadc" />
          <stop offset="70%" stopColor="#e6dac6" />
          <stop offset="100%" stopColor="#d8c9af" />
        </linearGradient>
        <linearGradient id={gradientId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={colors.body} />
          <stop offset="100%" stopColor={colors.bodyDark} />
        </linearGradient>
      </defs>

      <rect width="640" height="400" fill={`url(#${skyId})`} />
      <circle cx="512" cy="96" r="54" fill="#e85d2a" opacity="0.82" />
      <circle cx="512" cy="96" r="82" fill="none" stroke="#e85d2a" opacity="0.18" />

      <path d="M0 300 H640 V400 H0 Z" fill="#cfc2ab" />
      <path d="M0 300 H640" stroke="#b7a88f" strokeWidth="2" />
      <path
        d="M30 352 H610"
        stroke="#f6f3ec"
        strokeWidth="5"
        strokeDasharray="34 26"
        opacity="0.75"
      />

      <ellipse cx="330" cy="326" rx="238" ry="24" fill="#16201c" opacity="0.14" />

      <g>
        <path d={shape.body} fill={`url(#${gradientId})`} />
        <path
          d={shape.body}
          fill="none"
          stroke={colors.accent}
          strokeWidth="3"
          strokeLinejoin="round"
          opacity="0.55"
        />

        {shape.windows.map((window, index) => (
          <path
            key={index}
            d={window}
            fill={colors.glass}
            stroke={colors.accent}
            strokeWidth="2"
            opacity="0.95"
          />
        ))}

        <path
          d={`M${shape.wheelRadius + 118} 246 H${570 - shape.wheelRadius}`}
          stroke={colors.accent}
          strokeWidth="2"
          opacity="0.35"
        />

        <rect
          x="548"
          y={shape.lightY}
          width="22"
          height="12"
          rx="6"
          fill="#f6e7bd"
          stroke={colors.accent}
          strokeWidth="2"
        />
        <rect
          x="88"
          y={shape.lightY}
          width="18"
          height="10"
          rx="5"
          fill="#d96a4b"
          stroke={colors.accent}
          strokeWidth="2"
        />

        <path
          d={`M${shape.wheelRadius + 160} 236 V300`}
          stroke={colors.accent}
          strokeWidth="2"
          opacity="0.35"
        />
        <path
          d={`M${shape.wheelRadius + 310} 226 V300`}
          stroke={colors.accent}
          strokeWidth="2"
          opacity="0.25"
        />
      </g>

      {[190, 470].map((cx) => (
        <g key={cx}>
          <circle cx={cx} cy={shape.wheelY} r={shape.wheelRadius} fill="#1b1e1a" />
          <circle
            cx={cx}
            cy={shape.wheelY}
            r={shape.wheelRadius - 12}
            fill="#d9d2c3"
            stroke="#b7aa93"
            strokeWidth="2"
          />
          <circle cx={cx} cy={shape.wheelY} r="8" fill="#6f7a6e" />
          {[0, 60, 120, 180, 240, 300].map((angle) => (
            <line
              key={angle}
              x1={cx}
              y1={shape.wheelY}
              x2={cx + (shape.wheelRadius - 16) * Math.cos((angle * Math.PI) / 180)}
              y2={shape.wheelY + (shape.wheelRadius - 16) * Math.sin((angle * Math.PI) / 180)}
              stroke="#b7aa93"
              strokeWidth="2"
            />
          ))}
        </g>
      ))}
    </svg>
  );
}
