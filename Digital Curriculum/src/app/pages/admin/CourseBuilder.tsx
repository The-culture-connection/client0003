/**
 * Unified Course Builder
 * Combines course metadata, image upload for lesson content, preview, and publish
 */

import { useState, useEffect } from "react";
import { useNavigate, useParams } from "react-router";
import { Card } from "../../components/ui/card";
import { Button } from "../../components/ui/button";
import { Input } from "../../components/ui/input";
import { Textarea } from "../../components/ui/textarea";
import { Label } from "../../components/ui/label";
import { Badge } from "../../components/ui/badge";
import { Progress } from "../../components/ui/progress";
import { Separator } from "../../components/ui/separator";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../../components/ui/tabs";
import {
  Upload,
  ImageIcon,
  Loader2,
  CheckCircle2,
  XCircle,
  Plus,
  Trash2,
  Eye,
  Save,
  Send,
  AlertCircle,
  X,
  Video,
  GripVertical,
  ChevronLeft,
  ChevronRight,
  ChevronUp,
  ChevronDown,
  ClipboardList,
  GitMerge,
} from "lucide-react";
import { useAuth } from "../../components/auth/AuthProvider";
import { trackEvent } from "../../analytics/trackEvent";
import { WEB_ANALYTICS_EVENTS } from "@mortar/analytics-contract/mortarAnalyticsContract";
import {
  createCurriculum,
  createModule,
  createChapter,
  createLesson,
  getLesson,
  getSlides,
  getBlocks,
  getChapters,
  publishLesson,
  updateLesson,
  getLessonImages,
  getLessonContent,
  setLessonContentSlides,
  uploadSingleImageForLesson,
  uploadVideoForLesson,
  type Lesson,
  type Slide,
  type Block,
  type LessonImage,
  type LessonContentSlide,
  type QuizQuestion,
  type SlidePopup,
  type SlideLink,
} from "../../lib/curriculum";
import {
  createCourse,
  updateCourse,
  bumpCourseContentVersion,
  setCourseLessonQuiz,
  setCourseLessonSurveyCheckpoints,
  getCourse,
  getCourseLessonQuiz,
  getCourseLessonSurveyCheckpoints,
  deleteCourse,
  type Course,
} from "../../lib/courses";
import {
  collection,
  query,
  where,
  getDocs,
  getDoc,
  doc,
  onSnapshot,
  setDoc,
  serverTimestamp,
} from "firebase/firestore";
import { getDownloadURL, ref, uploadBytes } from "firebase/storage";
import { db, storage } from "../../lib/firebase";
import { SlideRenderer } from "../../components/curriculum/SlideRenderer";
import { MediaVideoBlock } from "../../components/curriculum/MediaVideoBlock";
import { SlideImageWithPopups } from "../../components/curriculum/SlideImageWithPopups";
import { AddVideoSlideDialog, type VideoSlideInput } from "../../components/curriculum/AddVideoSlideDialog";
import { SlidePopupsEditor } from "../../components/curriculum/SlidePopupsEditor";
import { SlideLinksEditor } from "../../components/curriculum/SlideLinksEditor";
import { Dialog, DialogContent, DialogHeader, DialogTitle } from "../../components/ui/dialog";
import { SKILL_CATEGORIES, ALL_SKILLS, type SkillCategory } from "../../lib/onboardingData";
import { Checkbox } from "../../components/ui/checkbox";
import { LessonSurveyCheckpointEditor } from "../../components/admin/LessonSurveyCheckpointEditor";
import { CourseProductKeysPanel } from "../../components/admin/CourseProductKeysPanel";
import { mergeDraftLessons, persistMergedMediaLesson } from "../../lib/mergeLessons";
import {
  type DraftSlide,
  type DraftLessonSurvey,
  newDraftLessonSurvey,
} from "./courseBuilderTypes";
import type { LessonSurveyCheckpoint } from "../../lib/curriculum";

export type { DraftSlide, DraftLessonSurvey } from "./courseBuilderTypes";

type ImageUploadStatus = "idle" | "uploading" | "success" | "error";

/** One multiple-choice question in the builder (before save) */
export interface DraftQuizQuestion {
  question: string;
  optionA: string;
  optionB: string;
  optionC: string;
  optionD: string;
  correctAnswer: "A" | "B" | "C" | "D";
}

interface ModuleData {
  id?: string;
  title: string;
  description: string;
  price: string;
  durationMonths: string;
  skills?: string[];
  completionBadgeIds?: string[];
  lessonCount: number;
  lessons: Array<{
    title: string;
    /** Legacy: kept for backward compat; new flow uses slides */
    imageFiles?: File[];
    /** Ordered slides: image (upload) or video (YouTube link) */
    slides: DraftSlide[];
    imageUploadStatus?: ImageUploadStatus;
    lessonId?: string;
    /** Quiz at end of lesson */
    quizEnabled?: boolean;
    quizQuestions?: DraftQuizQuestion[];
    quizMaxAttempts?: number;
    quizPassPercentage?: number;
    /** Surveys at any point in the lesson (after a slide or at end) */
    surveys?: DraftLessonSurvey[];
  }>;
}

function draftSurveysToCheckpoints(lesson: {
  surveys?: DraftLessonSurvey[];
}): LessonSurveyCheckpoint[] {
  return (lesson.surveys ?? [])
    .map((s, i) => {
      const questions = (s.surveyQuestions ?? [])
        .filter((q) => (q.question?.trim() ?? "") !== "")
        .map((q, qi) => ({ order: qi, question: q.question.trim() }));
      if (questions.length === 0) return null;
      return {
        id: s.id,
        enabled: s.enabled !== false,
        afterSlideIndex: s.afterSlideIndex ?? -1,
        order: i,
        title: (s.title ?? "").trim() || "Survey",
        questions,
        generatePdfOnComplete: s.generatePdfOnComplete ?? false,
        dataroomFolderId: s.dataroomFolderId,
        aiAnalysis:
          s.surveyAiAnalysisEnabled ?? false
            ? {
                enabled: true,
                prompt: (s.surveyAiPrompt ?? "").trim(),
                criteria: (s.surveyAiCriteria ?? "").trim(),
              }
            : { enabled: false, prompt: "", criteria: "" },
      } satisfies LessonSurveyCheckpoint;
    })
    .filter((c): c is LessonSurveyCheckpoint => c !== null);
}

function slugifyBadgeId(raw: string): string {
  return raw
    .trim()
    .toLowerCase()
    .replace(/\s+/g, "_")
    .replace(/[^a-z0-9_]+/g, "_")
    .replace(/_+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 64);
}

export function CourseBuilder() {
  const navigate = useNavigate();
  const { courseId: editingCourseId } = useParams<{ courseId: string }>();
  const { user } = useAuth();

  const [activeTab, setActiveTab] = useState("metadata");
  const [isSaving, setIsSaving] = useState(false);
  const [isMergingLessons, setIsMergingLessons] = useState(false);
  const [isPublishing, setIsPublishing] = useState(false);
  const [isLoadingEdit, setIsLoadingEdit] = useState(!!editingCourseId);
  const [deleteConfirmOpen, setDeleteConfirmOpen] = useState(false);
  const [isDeleting, setIsDeleting] = useState(false);
  const [isPushingUpdate, setIsPushingUpdate] = useState(false);

  // Course Metadata
  const [courseTitle, setCourseTitle] = useState("");
  const [courseDescription, setCourseDescription] = useState("");
  /** Price for buying every paid module at once ("" = no bundle offered). */
  const [bundlePrice, setBundlePrice] = useState("");

  // Modules
  const [moduleCount, setModuleCount] = useState(1);
  const [modules, setModules] = useState<ModuleData[]>([
    {
      title: "",
      description: "",
      price: "",
      durationMonths: "",
      skills: [],
      completionBadgeIds: [],
      lessonCount: 1,
      lessons: [
        {
          title: "",
          imageFiles: [],
          slides: [],
          imageUploadStatus: "idle",
          quizEnabled: false,
          quizQuestions: [],
          quizMaxAttempts: 3,
          quizPassPercentage: 70,
          surveys: [],
        },
      ],
    },
  ]);

  // Assignment
  const [assignmentType, setAssignmentType] = useState<"role" | "user">("role");
  const [selectedRoles, setSelectedRoles] = useState<string[]>([]);
  const [userEmailInput, setUserEmailInput] = useState("");
  const [userEmailError, setUserEmailError] = useState<string | null>(null);
  /** For "Specific User": list of validated { email, userId } so admin can assign multiple users */
  const [assignedUsers, setAssignedUsers] = useState<Array<{ email: string; userId: string }>>([]);

  // Created course/curriculum IDs
  const [curriculumId, setCurriculumId] = useState<string | null>(null);
  const [createdCourseId, setCreatedCourseId] = useState<string | null>(null);
  const [previewLessonId, setPreviewLessonId] = useState<string | null>(null);
  const [previewModuleId, setPreviewModuleId] = useState<string | null>(null);
  const [previewLessonSlides, setPreviewLessonSlides] = useState<DraftSlide[] | null>(null);
  const [previewLessonTitle, setPreviewLessonTitle] = useState<string>("");
  const [isPreviewOpen, setIsPreviewOpen] = useState(false);
  const [expandedSkillsModuleIndex, setExpandedSkillsModuleIndex] = useState<number | null>(null);
  const [newBadgeNamesByModule, setNewBadgeNamesByModule] = useState<Record<number, string>>({});
  const [newBadgeDescriptionsByModule, setNewBadgeDescriptionsByModule] = useState<Record<number, string>>({});
  const [newBadgeImageUrlsByModule, setNewBadgeImageUrlsByModule] = useState<Record<number, string>>({});
  const [newBadgeImageFilesByModule, setNewBadgeImageFilesByModule] = useState<Record<number, File | null>>({});
  const [creatingBadgeByModule, setCreatingBadgeByModule] = useState<Record<number, boolean>>({});
  /** Which survey question row is edited (per module/lesson)—dropdown target */
  const [activeSurveyQuestionByLesson, setActiveSurveyQuestionByLesson] = useState<Record<string, number>>({});
  /** Which quiz question row is edited (per module/lesson)—dropdown target */
  const [activeQuizQuestionByLesson, setActiveQuizQuestionByLesson] = useState<Record<string, number>>({});
  /** Add-video dialog target lesson */
  const [videoDialogTarget, setVideoDialogTarget] = useState<{ moduleIndex: number; lessonIndex: number } | null>(null);
  /** Popups editor target slide */
  const [popupsEditorTarget, setPopupsEditorTarget] = useState<{
    moduleIndex: number;
    lessonIndex: number;
    slideIndex: number;
  } | null>(null);
  /** Slide link-buttons editor target slide */
  const [linksEditorTarget, setLinksEditorTarget] = useState<{
    moduleIndex: number;
    lessonIndex: number;
    slideIndex: number;
  } | null>(null);
  /**
   * Lessons whose slide METADATA (popups, link buttons) was edited in this
   * session, keyed "moduleIndex:lessonIndex".
   *
   * The save path below deliberately skips rewriting lesson content for a
   * preexisting lesson unless new media was uploaded, so that merely opening a
   * migrated course cannot clobber it. Editing popups or links uploads nothing,
   * so without this set those edits were discarded on save — the reason slide
   * link buttons never appeared for beta testers even once an editor existed.
   */
  const [slidesDirtyLessons, setSlidesDirtyLessons] = useState<Set<string>>(new Set());

  const markSlidesDirty = (moduleIndex: number, lessonIndex: number) =>
    setSlidesDirtyLessons((prev) => new Set(prev).add(`${moduleIndex}:${lessonIndex}`));

  // Initialize curriculum structure (create new only when not editing)
  useEffect(() => {
    const initializeCurriculum = async () => {
      if (!user || curriculumId || editingCourseId) return;

      try {
        const newCurriculumId = await createCurriculum(
          courseTitle || "New Course",
          courseDescription || "",
          user.uid
        );
        setCurriculumId(newCurriculumId);
      } catch (error) {
        console.error("Error initializing curriculum:", error);
      }
    };

    initializeCurriculum();
  }, [user, courseTitle, curriculumId, editingCourseId]);

  // Load existing course when editing
  useEffect(() => {
    if (!editingCourseId || !user) {
      setIsLoadingEdit(false);
      return;
    }

    const loadCourseForEdit = async () => {
      setIsLoadingEdit(true);
      try {
        const course = await getCourse(editingCourseId);
        if (!course || !course.curriculumMapping) {
          alert("Course not found or has no curriculum mapping.");
          navigate("/admin");
          return;
        }

        const cid = course.curriculumMapping.curriculumId;
        setCourseTitle(course.title || "");
        setCourseDescription(course.description || "");
        setBundlePrice(course.bundlePrice ? String(course.bundlePrice) : "");
        setCreatedCourseId(editingCourseId);
        setCurriculumId(cid);

        if (course.assignedRoles?.length) {
          setAssignmentType("role");
          setSelectedRoles(course.assignedRoles);
        } else if (course.assignedUserIds?.length) {
          setAssignmentType("user");
          const usersWithEmails: Array<{ email: string; userId: string }> = [];
          for (const uid of course.assignedUserIds) {
            const userSnap = await getDoc(doc(db, "users", uid));
            const email = userSnap.exists() ? (userSnap.data()?.email as string) || "" : "";
            usersWithEmails.push({ email: email || uid, userId: uid });
          }
          setAssignedUsers(usersWithEmails);
        }

        const loadedModules: ModuleData[] = [];
        for (let mi = 0; mi < course.modules.length; mi++) {
          const mod = course.modules[mi];
          const mapMod = course.curriculumMapping!.modules[mi];
          const moduleId = mapMod?.moduleId;
          const chapterId = mapMod?.chapters?.[0]?.chapterId;
          const mapLessons = mapMod?.chapters?.[0]?.lessons ?? [];

          const lessons: ModuleData["lessons"] = [];
          for (let li = 0; li < mod.lessons.length; li++) {
            const lesson = mod.lessons[li];
            const lessonId = mapLessons[li]?.lessonId;
            const title = mapLessons[li]?.title ?? lesson.title ?? `Lesson ${li + 1}`;

            let slides: DraftSlide[] = [];
            let quizEnabled = false;
            let quizQuestions: DraftQuizQuestion[] = [];
            let quizMaxAttempts = 3;
            let quizPassPercentage = 70;
            let surveys: DraftLessonSurvey[] = [];

            if (lessonId && cid && moduleId && chapterId) {
              try {
                const [content, quiz, surveyCheckpoints] = await Promise.all([
                  getLessonContent(cid, moduleId, chapterId, lessonId),
                  getCourseLessonQuiz(editingCourseId, lessonId),
                  getCourseLessonSurveyCheckpoints(editingCourseId, lessonId),
                ]);
                slides = content.map((s) => {
                  if (s.type === "image") {
                    return {
                      type: "image" as const,
                      imagePreviewUrl: s.image_url,
                      existingImageUrl: s.image_url,
                      existingStoragePath: s.storage_path,
                      popups: s.popups ?? [],
                      links: s.links ?? [],
                    };
                  }
                  return {
                    type: "video" as const,
                    videoProvider: s.video_provider,
                    videoId: s.video_id,
                    videoUrl: s.video_url,
                    videoPreviewUrl: s.video_provider === "hosted" ? s.video_url : undefined,
                    existingVideoUrl: s.video_provider === "hosted" ? s.video_url : undefined,
                    existingVideoStoragePath: s.storage_path,
                    caption: s.caption,
                  };
                });
                if (quiz?.enabled && quiz.questions?.length) {
                  quizEnabled = true;
                  quizMaxAttempts = quiz.maxAttempts ?? 3;
                  quizPassPercentage = quiz.passPercentage ?? 70;
                  quizQuestions = (quiz.questions ?? [])
                    .sort((a, b) => a.order - b.order)
                    .map((q) => ({
                      question: q.question,
                      optionA: q.optionA,
                      optionB: q.optionB,
                      optionC: q.optionC,
                      optionD: q.optionD,
                      correctAnswer: q.correctAnswer,
                    }));
                }
                surveys = surveyCheckpoints.map((c) => ({
                  id: c.id,
                  afterSlideIndex: c.afterSlideIndex ?? -1,
                  enabled: c.enabled,
                  title: c.title ?? "",
                  surveyQuestions: (c.questions ?? [])
                    .sort((a, b) => a.order - b.order)
                    .map((q) => ({ question: q.question })),
                  generatePdfOnComplete: c.generatePdfOnComplete ?? false,
                  dataroomFolderId: c.dataroomFolderId,
                  surveyAiAnalysisEnabled: !!c.aiAnalysis?.enabled,
                  surveyAiPrompt: typeof c.aiAnalysis?.prompt === "string" ? c.aiAnalysis.prompt : "",
                  surveyAiCriteria:
                    typeof c.aiAnalysis?.criteria === "string" ? c.aiAnalysis.criteria : "",
                }));
              } catch (e) {
                console.warn("Load lesson content/quiz failed:", e);
              }
            }

            lessons.push({
              title,
              slides,
              imageUploadStatus: slides.length > 0 ? "success" : "idle",
              lessonId,
              quizEnabled,
              quizQuestions,
              quizMaxAttempts,
              quizPassPercentage,
              surveys,
            });
          }

          loadedModules.push({
            id: moduleId,
            title: mod.title || `Module ${mi + 1}`,
            description: mod.description ?? "",
            price: String(mod.price ?? 0),
            durationMonths: String(mod.durationMonths ?? 0),
            skills: mod.skills ?? [],
            completionBadgeIds: mod.completionBadgeIds ?? [],
            lessonCount: lessons.length,
            lessons,
          });
        }

        setModules(loadedModules);
        setModuleCount(loadedModules.length);
      } catch (err) {
        console.error("Error loading course for edit:", err);
        alert("Failed to load course.");
        navigate("/admin");
      } finally {
        setIsLoadingEdit(false);
      }
    };

    loadCourseForEdit();
  }, [editingCourseId, user, navigate]);

  const handleSetModuleCount = (count: number) => {
    if (count < 1) return;

    const newModules: ModuleData[] = [];
    for (let i = 0; i < count; i++) {
      if (modules[i]) {
        newModules.push(modules[i]);
      } else {
        newModules.push({
          title: "",
          description: "",
          price: "",
          durationMonths: "",
          skills: [],
          completionBadgeIds: [],
          lessonCount: 1,
          lessons: [
            {
              title: "",
              imageFiles: [],
              slides: [],
              imageUploadStatus: "idle",
              quizEnabled: false,
              quizQuestions: [],
              quizMaxAttempts: 3,
              quizPassPercentage: 70,
              surveys: [],
            },
          ],
        });
      }
    }
    setModules(newModules);
    setModuleCount(count);
  };

  const handleSetLessonCount = (moduleIndex: number, count: number) => {
    if (count < 1) return;

    const updated = [...modules];
    const currentLessons = updated[moduleIndex].lessons;
    const newLessons: ModuleData["lessons"] = [];

    for (let i = 0; i < count; i++) {
      if (currentLessons[i]) {
        newLessons.push(currentLessons[i]);
      } else {
        newLessons.push({
          title: "",
          imageFiles: [],
          slides: [],
          imageUploadStatus: "idle",
          quizEnabled: false,
          quizQuestions: [],
          quizMaxAttempts: 3,
          quizPassPercentage: 70,
          surveys: [],
        });
      }
    }

    updated[moduleIndex].lessons = newLessons;
    updated[moduleIndex].lessonCount = count;
    setModules(updated);
  };

  const handleMergeLessonWithNext = async (
    moduleIndex: number,
    lessonIndex: number
  ) => {
    const mod = modules[moduleIndex];
    const first = mod?.lessons[lessonIndex];
    const second = mod?.lessons[lessonIndex + 1];
    if (!first || !second) return;

    const firstTitle = first.title?.trim() || `Lesson ${lessonIndex + 1}`;
    const secondTitle = second.title?.trim() || `Lesson ${lessonIndex + 2}`;
    const confirmed = window.confirm(
      `Merge "${secondTitle}" into "${firstTitle}"?\n\nThe first lesson keeps its title. All slides from lesson ${lessonIndex + 1} are kept first, then all slides from lesson ${lessonIndex + 2}. Surveys placed after a slide in the second lesson move to the matching position in the combined lesson.`
    );
    if (!confirmed) return;

    setIsMergingLessons(true);
    try {
      const merged = mergeDraftLessons(first, second);

      if (
        curriculumId &&
        mod.id &&
        first.lessonId &&
        second.lessonId &&
        createdCourseId
      ) {
        const chapters = await getChapters(curriculumId, mod.id);
        const chapterId = chapters[0]?.id;
        if (!chapterId) {
          throw new Error("No chapter found for this module.");
        }
        await persistMergedMediaLesson({
          curriculumId,
          moduleId: mod.id,
          chapterId,
          courseId: createdCourseId,
          keepLessonId: first.lessonId,
          removeLessonId: second.lessonId,
          merged,
          draftSurveysToCheckpoints,
        });
      }

      const updated = [...modules];
      updated[moduleIndex].lessons[lessonIndex] = merged;
      updated[moduleIndex].lessons.splice(lessonIndex + 1, 1);
      updated[moduleIndex].lessonCount = updated[moduleIndex].lessons.length;
      setModules(updated);
    } catch (err) {
      console.error("Merge lessons failed:", err);
      alert(
        err instanceof Error
          ? err.message
          : "Failed to merge lessons. Save the course first if this is a new course."
      );
    } finally {
      setIsMergingLessons(false);
    }
  };

  const handleImageSelect = (
    moduleIndex: number,
    lessonIndex: number,
    e: React.ChangeEvent<HTMLInputElement>
  ) => {
    const files = e.target.files;
    if (!files?.length) return;
    const fileList = Array.from(files).filter((f) => f.type.startsWith("image/"));
    if (fileList.length === 0) {
      alert("Please select image files (JPG, PNG, GIF, or WebP)");
      return;
    }
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    if (!lesson.slides) lesson.slides = [];
    for (const file of fileList) {
      lesson.slides.push({
        type: "image",
        file,
        imagePreviewUrl: URL.createObjectURL(file),
      });
    }
    if (!lesson.title) lesson.title = `Lesson ${lessonIndex + 1}`;
    setModules(updated);
    e.target.value = "";
  };

  const handleAddSlideVideo = (
    moduleIndex: number,
    lessonIndex: number,
    input: VideoSlideInput
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    if (!lesson.slides) lesson.slides = [];
    lesson.slides.push({
      type: "video",
      videoProvider: input.videoProvider,
      videoId: input.videoId,
      videoUrl: input.videoUrl,
      videoFile: input.videoFile,
      videoPreviewUrl: input.videoFile ? URL.createObjectURL(input.videoFile) : undefined,
      caption: input.caption,
    });
    setModules(updated);
  };

  const handleSaveSlidePopups = (
    moduleIndex: number,
    lessonIndex: number,
    slideIndex: number,
    popups: SlidePopup[]
  ) => {
    const updated = [...modules];
    const slide = updated[moduleIndex].lessons[lessonIndex].slides?.[slideIndex];
    if (!slide || slide.type !== "image") return;
    slide.popups = popups;
    setModules(updated);
    markSlidesDirty(moduleIndex, lessonIndex);
  };

  const handleSaveSlideLinks = (
    moduleIndex: number,
    lessonIndex: number,
    slideIndex: number,
    links: SlideLink[]
  ) => {
    const updated = [...modules];
    const slide = updated[moduleIndex].lessons[lessonIndex].slides?.[slideIndex];
    if (!slide || slide.type !== "image") return;
    slide.links = links;
    setModules(updated);
    markSlidesDirty(moduleIndex, lessonIndex);
  };

  const handleRemoveSlide = (moduleIndex: number, lessonIndex: number, slideIndex: number) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    if (lesson.slides?.[slideIndex]?.imagePreviewUrl) {
      URL.revokeObjectURL(lesson.slides[slideIndex].imagePreviewUrl!);
    }
    if (lesson.slides?.[slideIndex]?.videoPreviewUrl) {
      URL.revokeObjectURL(lesson.slides[slideIndex].videoPreviewUrl!);
    }
    lesson.slides = lesson.slides?.filter((_, i) => i !== slideIndex) ?? [];
    setModules(updated);
  };

  const handleMoveSlide = (
    moduleIndex: number,
    lessonIndex: number,
    slideIndex: number,
    direction: -1 | 1
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const slides = lesson.slides ?? [];
    const newIndex = slideIndex + direction;
    if (newIndex < 0 || newIndex >= slides.length) return;
    [slides[slideIndex], slides[newIndex]] = [slides[newIndex], slides[slideIndex]];
    lesson.slides = [...slides];
    setModules(updated);
  };

  const setQuizEnabled = (moduleIndex: number, lessonIndex: number, enabled: boolean) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    lesson.quizEnabled = enabled;
    if (enabled && !lesson.quizQuestions?.length) lesson.quizQuestions = [];
    if (enabled && lesson.quizMaxAttempts == null) lesson.quizMaxAttempts = 3;
    if (enabled && lesson.quizPassPercentage == null) lesson.quizPassPercentage = 70;
    setModules(updated);
  };

  const addQuizQuestion = (moduleIndex: number, lessonIndex: number) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    if (!lesson.quizQuestions) lesson.quizQuestions = [];
    lesson.quizQuestions.push({
      question: "",
      optionA: "",
      optionB: "",
      optionC: "",
      optionD: "",
      correctAnswer: "A",
    });
    const lk = `${moduleIndex}-${lessonIndex}`;
    const newIdx = lesson.quizQuestions.length - 1;
    setActiveQuizQuestionByLesson((prev) => ({ ...prev, [lk]: newIdx }));
    setModules(updated);
  };

  const removeQuizQuestion = (moduleIndex: number, lessonIndex: number, qIndex: number) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const lk = `${moduleIndex}-${lessonIndex}`;
    lesson.quizQuestions = lesson.quizQuestions?.filter((_, i) => i !== qIndex) ?? [];
    const len = lesson.quizQuestions.length;
    setActiveQuizQuestionByLesson((prev) => {
      if (len === 0) {
        const { [lk]: _r, ...rest } = prev;
        return rest;
      }
      const prevActive = prev[lk] ?? 0;
      let next = prevActive;
      if (qIndex < prevActive) next = prevActive - 1;
      else if (qIndex === prevActive) next = Math.min(prevActive, len - 1);
      next = Math.max(0, Math.min(next, len - 1));
      return { ...prev, [lk]: next };
    });
    setModules(updated);
  };

  const updateQuizQuestion = (
    moduleIndex: number,
    lessonIndex: number,
    qIndex: number,
    field: keyof DraftQuizQuestion,
    value: string | number
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const q = lesson.quizQuestions?.[qIndex];
    if (!q) return;
    (q as Record<string, unknown>)[field] = value;
    setModules(updated);
  };

  const addLessonSurvey = (moduleIndex: number, lessonIndex: number) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    if (!lesson.surveys) lesson.surveys = [];
    const slideCount = lesson.slides?.length ?? 0;
    lesson.surveys.push(newDraftLessonSurvey(slideCount > 0 ? slideCount - 1 : -1));
    setModules(updated);
  };

  const removeLessonSurvey = (
    moduleIndex: number,
    lessonIndex: number,
    surveyId: string
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    lesson.surveys = (lesson.surveys ?? []).filter((s) => s.id !== surveyId);
    setModules(updated);
  };

  const updateLessonSurvey = (
    moduleIndex: number,
    lessonIndex: number,
    surveyId: string,
    patch: Partial<DraftLessonSurvey>
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const survey = lesson.surveys?.find((s) => s.id === surveyId);
    if (!survey) return;
    Object.assign(survey, patch);
    setModules(updated);
  };

  const addSurveyQuestion = (
    moduleIndex: number,
    lessonIndex: number,
    surveyId: string
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const survey = lesson.surveys?.find((s) => s.id === surveyId);
    if (!survey) return;
    if (!survey.surveyQuestions) survey.surveyQuestions = [];
    survey.surveyQuestions.push({ question: "" });
    const lk = `${moduleIndex}-${lessonIndex}-${surveyId}`;
    setActiveSurveyQuestionByLesson((prev) => ({
      ...prev,
      [lk]: survey.surveyQuestions!.length - 1,
    }));
    setModules(updated);
  };

  const removeSurveyQuestion = (
    moduleIndex: number,
    lessonIndex: number,
    surveyId: string,
    qIndex: number
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const survey = lesson.surveys?.find((s) => s.id === surveyId);
    if (!survey) return;
    const lk = `${moduleIndex}-${lessonIndex}-${surveyId}`;
    survey.surveyQuestions = survey.surveyQuestions?.filter((_, i) => i !== qIndex) ?? [];
    const len = survey.surveyQuestions.length;
    setActiveSurveyQuestionByLesson((prev) => {
      if (len === 0) {
        const { [lk]: _r, ...rest } = prev;
        return rest;
      }
      const prevActive = prev[lk] ?? 0;
      let next = prevActive;
      if (qIndex < prevActive) next = prevActive - 1;
      else if (qIndex === prevActive) next = Math.min(prevActive, len - 1);
      next = Math.max(0, Math.min(next, len - 1));
      return { ...prev, [lk]: next };
    });
    setModules(updated);
  };

  const updateSurveyQuestion = (
    moduleIndex: number,
    lessonIndex: number,
    surveyId: string,
    qIndex: number,
    value: string
  ) => {
    const updated = [...modules];
    const lesson = updated[moduleIndex].lessons[lessonIndex];
    const survey = lesson.surveys?.find((s) => s.id === surveyId);
    const q = survey?.surveyQuestions?.[qIndex];
    if (!q) return;
    q.question = value;
    setModules(updated);
  };

  const handleSaveCourse = async (): Promise<string | null> => {
    if (!curriculumId || !user) return null;

    setIsSaving(true);
    try {
      // Create modules, chapters, and lessons
      const courseModules = [];
      const mapping: any = {
        curriculumId,
        modules: [],
      };
      let accumulatedModules = [...modules];

      for (let moduleIndex = 0; moduleIndex < modules.length; moduleIndex++) {
        const moduleData = accumulatedModules[moduleIndex];

        let moduleId = moduleData.id;
        if (!moduleId) {
          moduleId = await createModule(
            curriculumId,
            moduleData.title || `Module ${moduleIndex + 1}`,
            moduleIndex + 1
          );
          accumulatedModules[moduleIndex].id = moduleId;
        }

        let chapterId: string;
        const chapters = await getChapters(curriculumId, moduleId);
        if (chapters.length > 0 && chapters[0].id) {
          chapterId = chapters[0].id;
        } else {
          chapterId = await createChapter(
            curriculumId,
            moduleId,
            "Main Chapter",
            1
          );
        }

        const moduleLessons = [];

        for (let lessonIndex = 0; lessonIndex < moduleData.lessons.length; lessonIndex++) {
          const lessonData = moduleData.lessons[lessonIndex];

          let lessonId = lessonData.lessonId;
          const slides = lessonData.slides ?? [];
          const hasContent = slides.length > 0;
          // Guard against clobbering existing (e.g. migrated) lesson content: only
          // (re)write slides when the admin actually uploaded new media, or the
          // lesson is brand new. A preexisting lesson that was merely opened/loaded
          // (all slides are existing, no new files) is left untouched.
          const lessonPreexisted = !!lessonId;
          const hasNewUploads = slides.some((s) => s.file || s.videoFile);
          // …but popup/link edits upload nothing, so they need their own signal
          // or they are silently dropped on save.
          const slidesMetadataEdited = slidesDirtyLessons.has(
            `${moduleIndex}:${lessonIndex}`
          );
          const shouldWriteContent =
            hasContent && (!lessonPreexisted || hasNewUploads || slidesMetadataEdited);

          if (!lessonId) {
            lessonId = await createLesson(
              curriculumId,
              moduleId,
              chapterId,
              lessonData.title || `Lesson ${lessonIndex + 1}`,
              lessonIndex + 1,
              user.uid,
              hasContent ? { content_type: "media" } : undefined
            );
            accumulatedModules[moduleIndex].lessons[lessonIndex].lessonId = lessonId;
          }

          if (shouldWriteContent && lessonId) {
            try {
              accumulatedModules[moduleIndex].lessons[lessonIndex].imageUploadStatus = "uploading";
              setModules(accumulatedModules);
              await updateLesson(
                curriculumId,
                moduleId,
                chapterId,
                lessonId,
                { content_type: "media" }
              );
              const contentSlides: Omit<LessonContentSlide, "id" | "created_at" | "updated_at">[] = [];
              for (let i = 0; i < slides.length; i++) {
                const s = slides[i];
                if (s.type === "image") {
                  if (s.file) {
                    const { storage_path, image_url } = await uploadSingleImageForLesson(
                      s.file,
                      curriculumId,
                      moduleId,
                      lessonId
                    );
                    contentSlides.push({
                      order: i,
                      type: "image",
                      image_url,
                      storage_path,
                      alt_text: s.file.name,
                      popups: s.popups?.length ? s.popups : undefined,
                      links: s.links?.length ? s.links : undefined,
                    });
                  } else if (s.existingImageUrl) {
                    contentSlides.push({
                      order: i,
                      type: "image",
                      image_url: s.existingImageUrl,
                      storage_path: s.existingStoragePath ?? "",
                      alt_text: "Slide",
                      popups: s.popups?.length ? s.popups : undefined,
                      links: s.links?.length ? s.links : undefined,
                    });
                  }
                } else if (s.videoFile) {
                  const { storage_path, video_url } = await uploadVideoForLesson(
                    s.videoFile,
                    curriculumId,
                    moduleId,
                    lessonId
                  );
                  contentSlides.push({
                    order: i,
                    type: "video",
                    video_provider: "hosted",
                    video_url,
                    storage_path,
                    caption: s.caption,
                    background_color: "#000000",
                  });
                } else if (s.existingVideoUrl && s.videoProvider === "hosted") {
                  contentSlides.push({
                    order: i,
                    type: "video",
                    video_provider: "hosted",
                    video_url: s.existingVideoUrl,
                    storage_path: s.existingVideoStoragePath ?? "",
                    caption: s.caption,
                    background_color: "#000000",
                  });
                } else {
                  const provider = s.videoProvider ?? (s.videoId ? "youtube" : "external");
                  contentSlides.push({
                    order: i,
                    type: "video",
                    video_provider: provider,
                    video_id: s.videoId,
                    video_url: s.videoUrl,
                    caption: s.caption,
                    background_color: "#000000",
                  });
                }
              }
              await setLessonContentSlides(
                curriculumId,
                moduleId,
                chapterId,
                lessonId,
                contentSlides
              );
              accumulatedModules[moduleIndex].lessons[lessonIndex].imageUploadStatus = "success";
            } catch (imgErr) {
              console.error("Error saving lesson content:", imgErr);
              accumulatedModules[moduleIndex].lessons[lessonIndex].imageUploadStatus = "error";
              setModules(accumulatedModules);
              throw imgErr;
            }
          }

          moduleLessons.push({
            title: lessonData.title || `Lesson ${lessonIndex + 1}`,
            order: lessonIndex + 1,
          });
        }

        setModules(accumulatedModules);

        const moduleObj: any = {
          id: moduleId,
          title: moduleData.title || `Module ${moduleIndex + 1}`,
          order: moduleIndex + 1,
          price: parseFloat(moduleData.price || "0"),
          durationMonths: parseFloat(moduleData.durationMonths || "0"),
          skills: moduleData.skills ?? [],
          completionBadgeIds: moduleData.completionBadgeIds ?? [],
          lessons: moduleLessons,
        };
        
        // Only add description if it has a value
        if (moduleData.description && moduleData.description.trim()) {
          moduleObj.description = moduleData.description.trim();
        }
        
        courseModules.push(moduleObj);

        mapping.modules.push({
          moduleId,
          chapters: [{
            chapterId,
            lessons: moduleLessons.map((l, i) => ({
              lessonId: accumulatedModules[moduleIndex].lessons[i]?.lessonId || "",
              title: l.title || `Lesson ${i + 1}`,
            })),
          }],
        });
      }

      // Create course document - filter out undefined values
      const courseData: any = {
        title: courseTitle || "Untitled Course",
        currency: "USD",
        modules: courseModules,
        createdBy: user.uid,
        status: createdCourseId ? undefined : "draft",
        curriculumMapping: mapping,
      };

      const bundleDollars = parseFloat(bundlePrice || "0");
      courseData.bundlePrice = Number.isFinite(bundleDollars) && bundleDollars > 0 ? bundleDollars : 0;

      // Only add description if it has a value
      if (courseDescription && courseDescription.trim()) {
        courseData.description = courseDescription.trim();
      }

      // Only add assignment fields if they have values
      if (assignmentType === "role" && selectedRoles.length > 0) {
        courseData.assignedRoles = selectedRoles;
      } else if (assignmentType === "user" && assignedUsers.length > 0) {
        courseData.assignedUserIds = assignedUsers.map((u) => u.userId);
      }

      // Remove any undefined values before saving
      const cleanCourseData = Object.fromEntries(
        Object.entries(courseData).filter(([_, value]) => value !== undefined)
      );

      if (createdCourseId) {
        console.log("[SAVE] Updating existing course:", createdCourseId);
        await updateCourse(createdCourseId, cleanCourseData as Partial<Course>);
        const courseIdToUse = createdCourseId;
        for (const mod of accumulatedModules) {
          for (const lesson of mod.lessons) {
            if (!lesson.lessonId) continue;
            const quizEnabled = lesson.quizEnabled ?? false;
            const questions = lesson.quizQuestions ?? [];
            const validQuestions: QuizQuestion[] = quizEnabled
              ? questions
                  .filter(
                    (q) =>
                      (q.question?.trim() ?? "") !== "" &&
                      [q.optionA, q.optionB, q.optionC, q.optionD].every(
                        (o) => (o?.trim() ?? "") !== ""
                      )
                  )
                  .map((q, i) => ({
                    order: i,
                    question: q.question.trim(),
                    optionA: q.optionA.trim(),
                    optionB: q.optionB.trim(),
                    optionC: q.optionC.trim(),
                    optionD: q.optionD.trim(),
                    correctAnswer: q.correctAnswer,
                  }))
              : [];
            // Only write a quiz when the admin actually has an enabled quiz with
            // questions — never overwrite an existing quiz with a disabled/empty
            // default (this was wiping migrated quizzes when lessons were opened).
            if (quizEnabled && validQuestions.length > 0) {
              await setCourseLessonQuiz(courseIdToUse, lesson.lessonId, {
                enabled: true,
                maxAttempts: Math.max(1, lesson.quizMaxAttempts ?? 3),
                passPercentage: Math.min(100, Math.max(0, lesson.quizPassPercentage ?? 70)),
                questions: validQuestions,
              });
            }
            for (const s of lesson.surveys ?? []) {
              if (s.generatePdfOnComplete && !s.dataroomFolderId) {
                alert("Select a Data Room folder for each survey that exports a PDF.");
                return null;
              }
            }
            // Only write surveys when there are some — don't wipe existing (e.g.
            // migrated) survey checkpoints with an empty list.
            const updateCheckpoints = draftSurveysToCheckpoints(lesson);
            if (updateCheckpoints.length > 0) {
              await setCourseLessonSurveyCheckpoints(courseIdToUse, lesson.lessonId, updateCheckpoints);
            }
          }
        }
        alert("Course updated!");
        trackEvent(WEB_ANALYTICS_EVENTS.ADMIN_COURSE_BUILDER_SAVE_CLICKED, {
          course_id: createdCourseId,
          is_update: true,
        });
        return createdCourseId;
      } else {
        console.log("[SAVE] Creating new course with data:", cleanCourseData);
        const courseId = await createCourse(cleanCourseData as Omit<Course, "id" | "createdAt" | "updatedAt">);
        console.log("[SAVE] Course created with ID:", courseId);
        setCreatedCourseId(courseId);
        for (const mod of accumulatedModules) {
          for (const lesson of mod.lessons) {
            if (!lesson.lessonId) continue;
            const quizEnabled = lesson.quizEnabled ?? false;
            const questions = lesson.quizQuestions ?? [];
            const validQuestions: QuizQuestion[] = quizEnabled
              ? questions
                  .filter(
                    (q) =>
                      (q.question?.trim() ?? "") !== "" &&
                      [q.optionA, q.optionB, q.optionC, q.optionD].every(
                        (o) => (o?.trim() ?? "") !== ""
                      )
                  )
                  .map((q, i) => ({
                    order: i,
                    question: q.question.trim(),
                    optionA: q.optionA.trim(),
                    optionB: q.optionB.trim(),
                    optionC: q.optionC.trim(),
                    optionD: q.optionD.trim(),
                    correctAnswer: q.correctAnswer,
                  }))
              : [];
            // Only write a quiz when the admin actually has an enabled quiz with
            // questions — never overwrite an existing quiz with a disabled/empty default.
            if (quizEnabled && validQuestions.length > 0) {
              await setCourseLessonQuiz(courseId, lesson.lessonId, {
                enabled: true,
                maxAttempts: Math.max(1, lesson.quizMaxAttempts ?? 3),
                passPercentage: Math.min(100, Math.max(0, lesson.quizPassPercentage ?? 70)),
                questions: validQuestions,
              });
            }
            for (const s of lesson.surveys ?? []) {
              if (s.generatePdfOnComplete && !s.dataroomFolderId) {
                alert("Select a Data Room folder for each survey that exports a PDF.");
                return null;
              }
            }
            // Only write surveys when there are some — don't wipe existing checkpoints.
            const createCheckpoints = draftSurveysToCheckpoints(lesson);
            if (createCheckpoints.length > 0) {
              await setCourseLessonSurveyCheckpoints(courseId, lesson.lessonId, createCheckpoints);
            }
          }
        }
        alert("Course saved as draft!");
        trackEvent(WEB_ANALYTICS_EVENTS.ADMIN_COURSE_BUILDER_SAVE_CLICKED, {
          course_id: courseId,
          is_update: false,
        });
        return courseId;
      }
    } catch (error) {
      console.error("Error saving course:", error);
      alert("Failed to save course. Please try again.");
      return null;
    } finally {
      setIsSaving(false);
    }
  };

  const handlePublishCourse = async () => {
    console.log("[PUBLISH] Starting publish process...");

    // Always save first, then publish (save returns the course id to use)
    const courseIdToPublish = await handleSaveCourse();
    if (!courseIdToPublish) {
      alert("Failed to save course. Cannot publish.");
      return;
    }

    if (!curriculumId) {
      alert("No curriculum ID available. Please save the course first.");
      return;
    }

    setIsPublishing(true);
    try {
      console.log("[PUBLISH] Publishing lessons for course:", courseIdToPublish);
      let publishedCount = 0;
      let skippedCount = 0;

      for (const module of modules) {
        if (!module.id) {
          skippedCount++;
          continue;
        }

        const chapters = await getChapters(curriculumId, module.id);
        const chapterId = chapters.length > 0 ? chapters[0].id || "" : "";
        if (!chapterId) {
          skippedCount++;
          continue;
        }

        for (const lesson of module.lessons) {
          if (lesson.lessonId) {
            try {
              await publishLesson(curriculumId, module.id, chapterId, lesson.lessonId);
              publishedCount++;
            } catch (lessonError) {
              console.error("[PUBLISH] Error publishing lesson:", lessonError);
            }
          } else {
            skippedCount++;
          }
        }
      }

      await updateCourse(courseIdToPublish, { status: "published" });

      trackEvent(WEB_ANALYTICS_EVENTS.ADMIN_LESSON_DECK_PUBLISH_CLICKED, {
        course_id: courseIdToPublish,
        lessons_published: publishedCount,
        lessons_skipped: skippedCount,
      });
      alert(`Course published successfully! Published ${publishedCount} lessons.`);
      navigate("/admin");
    } catch (error) {
      console.error("[PUBLISH] Error publishing course:", error);
      alert(`Failed to publish course: ${error instanceof Error ? error.message : "Unknown error"}`);
    } finally {
      setIsPublishing(false);
    }
  };

  const handlePreviewLesson = async (moduleIndex: number, lessonIndex: number) => {
    const lesson = modules[moduleIndex].lessons[lessonIndex];
    const module = modules[moduleIndex];
    const slides = lesson.slides ?? [];

    if (slides.length === 0 && !lesson.lessonId) {
      alert("Add at least one slide (image or video) to this lesson, then try preview.");
      return;
    }

    setPreviewLessonId(lesson.lessonId || null);
    setPreviewModuleId(module.id || null);
    setPreviewLessonSlides(slides.length > 0 ? slides : null);
    setPreviewLessonTitle(lesson.title || `Lesson ${lessonIndex + 1}`);
    setIsPreviewOpen(true);
  };

  const handleValidateEmail = async () => {
    const email = userEmailInput.trim();
    if (!email) {
      setUserEmailError("Please enter an email address");
      return;
    }
    if (assignedUsers.some((u) => u.email.toLowerCase() === email.toLowerCase())) {
      setUserEmailError("This user is already in the list");
      return;
    }

    try {
      const usersRef = collection(db, "users");
      const q = query(usersRef, where("email", "==", email));
      const querySnapshot = await getDocs(q);

      if (querySnapshot.empty) {
        setUserEmailError("User with this email does not exist");
        return;
      }

      const userDoc = querySnapshot.docs[0];
      setAssignedUsers((prev) => [...prev, { email, userId: userDoc.id }]);
      setUserEmailInput("");
      setUserEmailError(null);
    } catch (error: any) {
      setUserEmailError(error.message || "User does not exist");
    }
  };

  const removeAssignedUser = (userId: string) => {
    setAssignedUsers((prev) => prev.filter((u) => u.userId !== userId));
  };

  const handleCreateModuleBadge = async (moduleIndex: number) => {
    if (!user) return;
    const name = (newBadgeNamesByModule[moduleIndex] ?? "").trim();
    const description = (newBadgeDescriptionsByModule[moduleIndex] ?? "").trim();
    const imageUrlInput = (newBadgeImageUrlsByModule[moduleIndex] ?? "").trim();
    const imageFile = newBadgeImageFilesByModule[moduleIndex] ?? null;
    if (!name) {
      alert("Enter a badge name first.");
      return;
    }

    const baseId = slugifyBadgeId(name);
    if (!baseId) {
      alert("Badge name must include letters or numbers.");
      return;
    }

    setCreatingBadgeByModule((prev) => ({ ...prev, [moduleIndex]: true }));
    try {
      let badgeId = baseId;
      let suffix = 2;
      while (true) {
        const snap = await getDoc(doc(db, "badge_definitions", badgeId));
        if (!snap.exists()) break;
        badgeId = `${baseId}_${suffix}`;
        suffix += 1;
      }

      let imageUrl = imageUrlInput || "";
      if (imageFile) {
        if (!imageFile.type.startsWith("image/")) {
          alert("Please upload a valid image file for the badge.");
          return;
        }
        const safe = imageFile.name.replace(/[^a-zA-Z0-9.-]/g, "_");
        const storagePath = `badge_bank/${Date.now()}_${safe}`;
        const storageRef = ref(storage, storagePath);
        await uploadBytes(storageRef, imageFile, {
          contentType: imageFile.type || "image/jpeg",
        });
        imageUrl = await getDownloadURL(storageRef);
      }

      await setDoc(
        doc(db, "badge_definitions", badgeId),
        {
          name,
          description: description || "",
          platform: "digital_curriculum",
          active: true,
          award_mode: "one_time",
          tier: "module_completion",
          updated_at: serverTimestamp(),
          created_at: serverTimestamp(),
          created_by_uid: user.uid,
          image_url: imageUrl || "",
        },
        { merge: true }
      );
      setModules((prev) => {
        const updated = [...prev];
        const current = updated[moduleIndex].completionBadgeIds ?? [];
        if (!current.includes(badgeId)) {
          updated[moduleIndex].completionBadgeIds = [...current, badgeId];
        }
        return updated;
      });
      setNewBadgeNamesByModule((prev) => ({ ...prev, [moduleIndex]: "" }));
      setNewBadgeDescriptionsByModule((prev) => ({ ...prev, [moduleIndex]: "" }));
      setNewBadgeImageUrlsByModule((prev) => ({ ...prev, [moduleIndex]: "" }));
      setNewBadgeImageFilesByModule((prev) => ({ ...prev, [moduleIndex]: null }));
    } catch (e) {
      console.error("Failed to create module badge:", e);
      alert("Could not create badge. Please try again.");
    } finally {
      setCreatingBadgeByModule((prev) => ({ ...prev, [moduleIndex]: false }));
    }
  };

  /**
   * Push the current content to all assignees. Saves any pending edits first,
   * then bumps the course content version so every assigned learner is re-opened
   * to the latest content on their next visit (completed learners must re-finish).
   */
  const handlePublishUpdate = async () => {
    const courseIdForUpdate = await handleSaveCourse();
    if (!courseIdForUpdate) {
      alert("Could not save the course, so the update was not pushed.");
      return;
    }
    setIsPushingUpdate(true);
    try {
      await bumpCourseContentVersion(courseIdForUpdate);
      alert(
        "Update pushed to assignees. Everyone assigned will get the latest content on their next visit, and anyone who had completed the course will be re-opened to finish the new material."
      );
    } catch (e) {
      console.error("Error pushing course update:", e);
      alert("Failed to push the update. Please try again.");
    } finally {
      setIsPushingUpdate(false);
    }
  };

  const handleDeleteCourse = async () => {
    if (!editingCourseId) return;
    setIsDeleting(true);
    try {
      await deleteCourse(editingCourseId);
      setDeleteConfirmOpen(false);
      navigate("/admin");
    } catch (err) {
      console.error("Error deleting course:", err);
      alert("Failed to delete course.");
    } finally {
      setIsDeleting(false);
    }
  };

  if (isLoadingEdit) {
    return (
      <div className="p-4 sm:p-6 max-w-7xl mx-auto flex items-center justify-center min-h-[60vh]">
        <div className="text-center">
          <Loader2 className="w-10 h-10 animate-spin text-accent mx-auto mb-4" />
          <p className="text-muted-foreground">Loading course...</p>
        </div>
      </div>
    );
  }

  return (
    <div className="p-4 sm:p-6 max-w-7xl mx-auto">
      <div className="mb-6">
        <h1 className="text-3xl font-bold mb-2">
          {editingCourseId ? "Edit course" : "Course Builder"}
        </h1>
        <p className="text-muted-foreground">
          {editingCourseId
            ? "Update course info, content, quizzes, assignments, and publish changes."
            : "Create your course by adding metadata, modules, and uploading lesson content"}
        </p>
      </div>

      <Tabs value={activeTab} onValueChange={setActiveTab} className="space-y-6">
        <TabsList>
          <TabsTrigger value="metadata">Course Info</TabsTrigger>
          <TabsTrigger value="modules">Modules & Lessons</TabsTrigger>
          <TabsTrigger value="assignment">Assignment</TabsTrigger>
          <TabsTrigger value="preview">Preview</TabsTrigger>
          <TabsTrigger value="productKeys">Product Keys</TabsTrigger>
        </TabsList>

        {/* Course Metadata Tab */}
        <TabsContent value="metadata" className="space-y-6">
          <Card className="p-6 space-y-4">
            <div className="space-y-2">
              <Label>Course Title *</Label>
              <Input
                placeholder="e.g., Introduction to Business"
                value={courseTitle}
                onChange={(e) => setCourseTitle(e.target.value)}
              />
            </div>

            <div className="space-y-2">
              <Label>Description</Label>
              <Textarea
                placeholder="Describe what students will learn..."
                value={courseDescription}
                onChange={(e) => setCourseDescription(e.target.value)}
                rows={4}
              />
            </div>

            <div className="space-y-2">
              <Label>Bundle price ($)</Label>
              <Input
                type="number"
                min="0"
                step="0.01"
                placeholder="e.g., 200 — leave blank for no bundle"
                value={bundlePrice}
                onChange={(e) => setBundlePrice(e.target.value)}
              />
              <p className="text-xs text-muted-foreground">
                One price for every paid module in the course. Learners who already own some modules
                are never charged more than the modules they have left.
              </p>
            </div>
          </Card>
        </TabsContent>

        {/* Modules & Lessons Tab */}
        <TabsContent value="modules" className="space-y-6">
          <Card className="p-6 space-y-4">
            <div className="space-y-2">
              <Label>Number of Modules *</Label>
              <div className="flex items-center gap-4">
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => handleSetModuleCount(moduleCount - 1)}
                  disabled={moduleCount <= 1}
                >
                  <X className="w-4 h-4" />
                </Button>
                <Input
                  type="number"
                  min="1"
                  value={moduleCount}
                  onChange={(e) =>
                    handleSetModuleCount(parseInt(e.target.value) || 1)
                  }
                  className="w-24 text-center"
                />
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => handleSetModuleCount(moduleCount + 1)}
                >
                  <Plus className="w-4 h-4" />
                </Button>
              </div>
            </div>
          </Card>

          <div className="space-y-6">
            {modules.map((module, moduleIndex) => (
              <Card key={moduleIndex} className="p-6 space-y-4">
                <h3 className="text-lg font-semibold">Module {moduleIndex + 1}</h3>

                <div className="space-y-2">
                  <Label>Module Title *</Label>
                  <Input
                    placeholder="e.g., Business Fundamentals"
                    value={module.title}
                    onChange={(e) => {
                      const updated = [...modules];
                      updated[moduleIndex].title = e.target.value;
                      setModules(updated);
                    }}
                  />
                </div>

                <div className="space-y-2">
                  <Label>Description</Label>
                  <Textarea
                    placeholder="What will students learn in this module?"
                    value={module.description}
                    onChange={(e) => {
                      const updated = [...modules];
                      updated[moduleIndex].description = e.target.value;
                      setModules(updated);
                    }}
                    rows={2}
                  />
                </div>

                <div className="grid grid-cols-2 gap-4">
                  <div className="space-y-2">
                    <Label>Price ($) *</Label>
                    <Input
                      type="number"
                      min="0"
                      step="0.01"
                      placeholder="0.00"
                      value={module.price}
                      onChange={(e) => {
                        const updated = [...modules];
                        updated[moduleIndex].price = e.target.value;
                        setModules(updated);
                      }}
                    />
                  </div>

                  <div className="space-y-2">
                    <Label>Duration (months) *</Label>
                    <Input
                      type="number"
                      min="0"
                      step="0.1"
                      placeholder="0"
                      value={module.durationMonths}
                      onChange={(e) => {
                        const updated = [...modules];
                        updated[moduleIndex].durationMonths = e.target.value;
                        setModules(updated);
                      }}
                    />
                  </div>
                </div>

                <div className="space-y-2">
                  <button
                    type="button"
                    onClick={() =>
                      setExpandedSkillsModuleIndex(
                        expandedSkillsModuleIndex === moduleIndex ? null : moduleIndex
                      )
                    }
                    className="flex items-center justify-between w-full text-left rounded border border-border px-3 py-2 hover:bg-muted/50"
                  >
                    <Label className="cursor-pointer font-normal">
                      Skills (optional)
                    </Label>
                    <span className="text-sm text-muted-foreground">
                      {(module.skills?.length ?? 0) > 0
                        ? `${module.skills!.length} selected`
                        : "None required"}
                    </span>
                  </button>
                  {expandedSkillsModuleIndex === moduleIndex && (
                    <div className="rounded border border-border bg-muted/20 p-4 space-y-3 max-h-64 overflow-y-auto">
                      <p className="text-xs text-muted-foreground">
                        Select skills this module helps develop. None required.
                      </p>
                      {Object.entries(SKILL_CATEGORIES).map(([category]) => {
                        const categorySkills = ALL_SKILLS.filter((s) => s.category === category);
                        const selected = module.skills ?? [];
                        return (
                          <div key={category}>
                            <p className="text-sm font-medium text-foreground mb-1">{category}</p>
                            <div className="flex flex-wrap gap-x-4 gap-y-1 pl-2">
                              {categorySkills.map(({ skill }) => (
                                <div key={skill} className="flex items-center gap-2">
                                  <Checkbox
                                    id={`module-${moduleIndex}-skill-${skill.replace(/\s+/g, "-")}`}
                                    checked={selected.includes(skill)}
                                    onCheckedChange={() => {
                                      const updated = [...modules];
                                      const current = updated[moduleIndex].skills ?? [];
                                      updated[moduleIndex].skills = current.includes(skill)
                                        ? current.filter((s) => s !== skill)
                                        : [...current, skill];
                                      setModules(updated);
                                    }}
                                  />
                                  <label
                                    htmlFor={`module-${moduleIndex}-skill-${skill.replace(/\s+/g, "-")}`}
                                    className="text-sm cursor-pointer"
                                  >
                                    {skill}
                                  </label>
                                </div>
                              ))}
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )}
                </div>

                <div className="space-y-2">
                  <Label className="text-muted-foreground">Module completion badges (optional)</Label>
                  <p className="text-xs text-muted-foreground">
                    Create badges only for this module. These badges are only awarded when this module is completed.
                  </p>
                  <div className="rounded border border-border bg-muted/10 p-3 space-y-2">
                    <Label className="text-xs text-muted-foreground">Create new badge for this module</Label>
                    <Input
                      placeholder="Badge name (required)"
                      value={newBadgeNamesByModule[moduleIndex] ?? ""}
                      onChange={(e) =>
                        setNewBadgeNamesByModule((prev) => ({ ...prev, [moduleIndex]: e.target.value }))
                      }
                    />
                    <Input
                      placeholder="Badge description (optional)"
                      value={newBadgeDescriptionsByModule[moduleIndex] ?? ""}
                      onChange={(e) =>
                        setNewBadgeDescriptionsByModule((prev) => ({ ...prev, [moduleIndex]: e.target.value }))
                      }
                    />
                    <Input
                      placeholder="Badge image URL (optional)"
                      value={newBadgeImageUrlsByModule[moduleIndex] ?? ""}
                      onChange={(e) =>
                        setNewBadgeImageUrlsByModule((prev) => ({ ...prev, [moduleIndex]: e.target.value }))
                      }
                    />
                    <Input
                      type="file"
                      accept="image/*"
                      onChange={(e) =>
                        setNewBadgeImageFilesByModule((prev) => ({
                          ...prev,
                          [moduleIndex]: e.target.files?.[0] ?? null,
                        }))
                      }
                    />
                    <p className="text-xs text-muted-foreground">
                      Optional image: upload a file or paste a URL (upload takes priority if both are provided).
                    </p>
                    <Button
                      type="button"
                      variant="outline"
                      size="sm"
                      onClick={() => void handleCreateModuleBadge(moduleIndex)}
                      disabled={creatingBadgeByModule[moduleIndex] === true}
                    >
                      {creatingBadgeByModule[moduleIndex] ? (
                        <>
                          <Loader2 className="w-3 h-3 mr-1 animate-spin" />
                          Creating...
                        </>
                      ) : (
                        "Create and attach badge"
                      )}
                    </Button>
                  </div>
                  <div className="rounded border border-border bg-muted/20 p-3 space-y-2">
                    <Label className="text-xs text-muted-foreground">Badges attached to this module</Label>
                    {(module.completionBadgeIds ?? []).length === 0 ? (
                      <p className="text-xs text-muted-foreground">No badges attached yet.</p>
                    ) : (
                      <div className="flex flex-wrap gap-2">
                        {(module.completionBadgeIds ?? []).map((badgeId) => (
                          <Badge key={badgeId} variant="outline" className="flex items-center gap-1">
                            {badgeId}
                            <button
                              type="button"
                              className="ml-1"
                              onClick={() => {
                                const updated = [...modules];
                                updated[moduleIndex].completionBadgeIds = (updated[moduleIndex].completionBadgeIds ?? []).filter(
                                  (id) => id !== badgeId
                                );
                                setModules(updated);
                              }}
                              aria-label={`Remove ${badgeId}`}
                            >
                              <X className="w-3 h-3" />
                            </button>
                          </Badge>
                        ))}
                      </div>
                    )}
                  </div>
                </div>

                <Separator />

                <div className="space-y-4">
                  <div className="flex items-center justify-between">
                    <Label>Lessons</Label>
                    <div className="flex items-center gap-2">
                      <Button
                        variant="outline"
                        size="sm"
                        onClick={() =>
                          handleSetLessonCount(moduleIndex, module.lessonCount - 1)
                        }
                        disabled={module.lessonCount <= 1}
                      >
                        <X className="w-3 h-3" />
                      </Button>
                      <Input
                        type="number"
                        min="1"
                        value={module.lessonCount}
                        onChange={(e) =>
                          handleSetLessonCount(
                            moduleIndex,
                            parseInt(e.target.value) || 1
                          )
                        }
                        className="w-20 text-center"
                      />
                      <Button
                        variant="outline"
                        size="sm"
                        onClick={() =>
                          handleSetLessonCount(moduleIndex, module.lessonCount + 1)
                        }
                      >
                        <Plus className="w-3 h-3" />
                      </Button>
                    </div>
                  </div>

                  <div className="space-y-3">
                    {module.lessons.map((lesson, lessonIndex) => {
                      const lessonPickerKey = `${moduleIndex}-${lessonIndex}`;
                      const quizList = lesson.quizQuestions ?? [];
                      const quizSelRaw = activeQuizQuestionByLesson[lessonPickerKey] ?? 0;
                      const quizEditIx =
                        quizList.length === 0 ? 0 : Math.min(Math.max(0, quizSelRaw), quizList.length - 1);
                      const quizAt = quizList[quizEditIx];
                      const lessonSurveys = lesson.surveys ?? [];
                      const slideCountForSurveys = lesson.slides?.length ?? 0;

                      return (
                      <div key={lessonIndex} className="space-y-0">
                      <Card className="p-4 border-border">
                        <div className="space-y-3">
                          <div className="space-y-2">
                            <Label>Lesson {lessonIndex + 1} Title *</Label>
                            <Input
                              placeholder={`e.g., Introduction to ${module.title || "Module"}`}
                              value={lesson.title}
                              onChange={(e) => {
                                const updated = [...modules];
                                updated[moduleIndex].lessons[lessonIndex].title =
                                  e.target.value;
                                setModules(updated);
                              }}
                            />
                          </div>

                          <div className="space-y-2">
                            <Label className="flex items-center gap-2">
                              <ImageIcon className="w-4 h-4 text-accent" />
                              Slides
                            </Label>
                            <p className="text-xs text-muted-foreground mb-2">
                              Add slides in order. Use the arrows on each row to reorder. Upload images or GIFs, add videos from your computer or a public link (YouTube, Canva, etc.), and optionally add emoji popups on image slides.
                            </p>
                            <div className="flex flex-wrap items-center gap-2">
                              <Input
                                type="file"
                                accept="image/*,.gif"
                                multiple
                                onChange={(e) =>
                                  handleImageSelect(moduleIndex, lessonIndex, e)
                                }
                                disabled={lesson.imageUploadStatus === "uploading"}
                                className="max-w-xs"
                              />
                              <Button
                                type="button"
                                variant="outline"
                                size="sm"
                                onClick={() =>
                                  setVideoDialogTarget({ moduleIndex, lessonIndex })
                                }
                                disabled={lesson.imageUploadStatus === "uploading"}
                              >
                                <Video className="w-4 h-4 mr-1" />
                                Add video
                              </Button>
                            </div>
                            {(lesson.slides?.length ?? 0) > 0 && (
                              <ul className="space-y-1 mt-2">
                                {lesson.slides!.map((slide, slideIdx) => (
                                  <li
                                    key={slideIdx}
                                    className="flex items-center gap-2 text-sm p-2 rounded border border-border bg-muted/30"
                                  >
                                    <GripVertical className="w-4 h-4 text-muted-foreground flex-shrink-0" aria-hidden />
                                    <span className="text-xs text-muted-foreground w-5 flex-shrink-0 tabular-nums">
                                      {slideIdx + 1}
                                    </span>
                                    <Badge variant="outline" className="text-xs">
                                      {slide.type === "image"
                                        ? slide.file?.type === "image/gif" || slide.file?.name?.endsWith(".gif")
                                          ? "GIF"
                                          : "Image"
                                        : slide.videoProvider === "hosted"
                                          ? "Video (upload)"
                                          : slide.videoProvider === "external"
                                            ? "Video (link)"
                                            : "Video"}
                                    </Badge>
                                    {slide.type === "image" && (
                                      <span className="truncate flex-1">
                                        {slide.file?.name ?? "Image"}
                                        {(slide.popups?.length ?? 0) > 0 && (
                                          <span className="text-muted-foreground ml-1">
                                            · {slide.popups!.length} popup{slide.popups!.length === 1 ? "" : "s"}
                                          </span>
                                        )}
                                        {(slide.links?.length ?? 0) > 0 && (
                                          <span className="text-muted-foreground ml-1">
                                            · {slide.links!.length} link{slide.links!.length === 1 ? "" : "s"}
                                          </span>
                                        )}
                                      </span>
                                    )}
                                    {slide.type === "video" && (
                                      <span className="truncate flex-1">
                                        {slide.videoFile?.name ??
                                          slide.videoId ??
                                          slide.videoUrl ??
                                          "Video"}
                                      </span>
                                    )}
                                    {slide.type === "image" && slide.imagePreviewUrl && (
                                      <Button
                                        type="button"
                                        variant="ghost"
                                        size="sm"
                                        className="h-7 text-xs"
                                        onClick={() =>
                                          setPopupsEditorTarget({
                                            moduleIndex,
                                            lessonIndex,
                                            slideIndex: slideIdx,
                                          })
                                        }
                                      >
                                        Popups
                                      </Button>
                                    )}
                                    {slide.type === "image" && slide.imagePreviewUrl && (
                                      <Button
                                        type="button"
                                        variant="ghost"
                                        size="sm"
                                        className="h-7 text-xs"
                                        onClick={() =>
                                          setLinksEditorTarget({
                                            moduleIndex,
                                            lessonIndex,
                                            slideIndex: slideIdx,
                                          })
                                        }
                                      >
                                        Links
                                      </Button>
                                    )}
                                    <div className="flex items-center flex-shrink-0">
                                      <Button
                                        type="button"
                                        variant="ghost"
                                        size="sm"
                                        className="h-7 w-7 p-0"
                                        title="Move slide up"
                                        onClick={() =>
                                          handleMoveSlide(moduleIndex, lessonIndex, slideIdx, -1)
                                        }
                                        disabled={slideIdx === 0}
                                      >
                                        <ChevronUp className="w-3 h-3" />
                                      </Button>
                                      <Button
                                        type="button"
                                        variant="ghost"
                                        size="sm"
                                        className="h-7 w-7 p-0"
                                        title="Move slide down"
                                        onClick={() =>
                                          handleMoveSlide(moduleIndex, lessonIndex, slideIdx, 1)
                                        }
                                        disabled={slideIdx === lesson.slides!.length - 1}
                                      >
                                        <ChevronDown className="w-3 h-3" />
                                      </Button>
                                    </div>
                                    <Button
                                      type="button"
                                      variant="ghost"
                                      size="sm"
                                      className="h-7 w-7 p-0"
                                      title="Remove slide"
                                      onClick={() =>
                                        handleRemoveSlide(moduleIndex, lessonIndex, slideIdx)
                                      }
                                    >
                                      <Trash2 className="w-3 h-3" />
                                    </Button>
                                  </li>
                                ))}
                              </ul>
                            )}
                          </div>

                          {lesson.imageUploadStatus === "uploading" && (
                            <div className="flex items-center gap-2 text-sm text-muted-foreground">
                              <Loader2 className="w-4 h-4 animate-spin" />
                              <span>Uploading...</span>
                            </div>
                          )}

                          {/* Quiz at end of lesson */}
                          <div className="space-y-3 pt-2 border-t border-border">
                            <div className="flex items-center gap-2">
                              <input
                                type="checkbox"
                                id={`quiz-${moduleIndex}-${lessonIndex}`}
                                checked={lesson.quizEnabled ?? false}
                                onChange={(e) =>
                                  setQuizEnabled(moduleIndex, lessonIndex, e.target.checked)
                                }
                                className="rounded border-border"
                              />
                              <Label
                                htmlFor={`quiz-${moduleIndex}-${lessonIndex}`}
                                className="flex items-center gap-1.5 cursor-pointer"
                              >
                                <ClipboardList className="w-4 h-4 text-accent" />
                                Quiz at end of lesson (must pass to complete)
                              </Label>
                            </div>
                            {lesson.quizEnabled && (
                              <>
                                <div className="grid grid-cols-2 gap-4">
                                  <div className="space-y-1">
                                    <Label className="text-xs">Max attempts</Label>
                                    <Input
                                      type="number"
                                      min={1}
                                      value={lesson.quizMaxAttempts ?? 3}
                                      onChange={(e) => {
                                        const updated = [...modules];
                                        updated[moduleIndex].lessons[lessonIndex].quizMaxAttempts =
                                          parseInt(e.target.value, 10) || 1;
                                        setModules(updated);
                                      }}
                                      className="h-8"
                                    />
                                  </div>
                                  <div className="space-y-1">
                                    <Label className="text-xs">Pass % (0–100)</Label>
                                    <Input
                                      type="number"
                                      min={0}
                                      max={100}
                                      value={lesson.quizPassPercentage ?? 70}
                                      onChange={(e) => {
                                        const updated = [...modules];
                                        updated[moduleIndex].lessons[lessonIndex].quizPassPercentage =
                                          parseInt(e.target.value, 10) || 0;
                                        setModules(updated);
                                      }}
                                      className="h-8"
                                    />
                                  </div>
                                </div>
                                <div className="space-y-2">
                                  <Label className="text-xs">Questions (multiple choice A–D)</Label>
                                  <Button
                                    type="button"
                                    variant="outline"
                                    size="sm"
                                    onClick={() => addQuizQuestion(moduleIndex, lessonIndex)}
                                  >
                                    <Plus className="w-3 h-3 mr-1" />
                                    Add question
                                  </Button>
                                  {(lesson.quizQuestions?.length ?? 0) > 0 && quizAt ? (
                                    <div className="space-y-2 rounded-md border border-border bg-muted/20 p-3">
                                      <div className="flex flex-wrap items-center gap-2">
                                        <Label
                                          htmlFor={`quiz-q-pick-${moduleIndex}-${lessonIndex}`}
                                          className="text-xs shrink-0"
                                        >
                                          Edit question
                                        </Label>
                                        <select
                                          id={`quiz-q-pick-${moduleIndex}-${lessonIndex}`}
                                          className="text-sm flex-1 min-w-[14rem] max-w-full border border-border rounded px-2 py-1 bg-background text-foreground"
                                          value={quizEditIx}
                                          onChange={(e) =>
                                            setActiveQuizQuestionByLesson((prev) => ({
                                              ...prev,
                                              [lessonPickerKey]: parseInt(e.target.value, 10),
                                            }))
                                          }
                                        >
                                          {(lesson.quizQuestions ?? []).map((qOpt, qi) => (
                                            <option key={qi} value={qi}>
                                              {`Q${qi + 1}: ${(qOpt.question?.trim() || "(no text yet)").slice(0, 72)}`}
                                            </option>
                                          ))}
                                        </select>
                                      </div>
                                      <div className="flex justify-between items-start gap-2">
                                        <span className="text-xs font-medium text-muted-foreground">
                                          Question {quizEditIx + 1} of {(lesson.quizQuestions ?? []).length}
                                        </span>
                                        <Button
                                          type="button"
                                          variant="ghost"
                                          size="sm"
                                          className="h-7 w-7 p-0 shrink-0"
                                          onClick={() =>
                                            removeQuizQuestion(moduleIndex, lessonIndex, quizEditIx)
                                          }
                                          aria-label={`Delete quiz question ${quizEditIx + 1}`}
                                        >
                                          <Trash2 className="w-3 h-3" />
                                        </Button>
                                      </div>
                                      <Input
                                        placeholder="Question text"
                                        value={quizAt.question}
                                        onChange={(e) =>
                                          updateQuizQuestion(
                                            moduleIndex,
                                            lessonIndex,
                                            quizEditIx,
                                            "question",
                                            e.target.value
                                          )
                                        }
                                        className="text-sm"
                                      />
                                      <div className="grid grid-cols-2 gap-2">
                                        {(["A", "B", "C", "D"] as const).map((opt) => (
                                          <div key={opt} className="flex items-center gap-1">
                                            <span className="text-xs w-5">{opt}.</span>
                                            <Input
                                              placeholder={`Option ${opt}`}
                                              value={
                                                quizAt[`option${opt}` as keyof DraftQuizQuestion] as string
                                              }
                                              onChange={(e) =>
                                                updateQuizQuestion(
                                                  moduleIndex,
                                                  lessonIndex,
                                                  quizEditIx,
                                                  `option${opt}` as keyof DraftQuizQuestion,
                                                  e.target.value
                                                )
                                              }
                                              className="text-sm h-8"
                                            />
                                          </div>
                                        ))}
                                      </div>
                                      <div className="flex items-center gap-2">
                                        <Label className="text-xs">Correct:</Label>
                                        <select
                                          value={quizAt.correctAnswer}
                                          onChange={(e) =>
                                            updateQuizQuestion(
                                              moduleIndex,
                                              lessonIndex,
                                              quizEditIx,
                                              "correctAnswer",
                                              e.target.value as "A" | "B" | "C" | "D"
                                            )
                                          }
                                          className="text-sm border border-border rounded px-2 py-1 bg-background"
                                        >
                                          <option value="A">A</option>
                                          <option value="B">B</option>
                                          <option value="C">C</option>
                                          <option value="D">D</option>
                                        </select>
                                      </div>
                                    </div>
                                  ) : null}
                                </div>
                              </>
                            )}
                          </div>

                          {/* Surveys (multiple, any placement in lesson) */}
                          <div className="space-y-3 pt-2 border-t border-border">
                            <div className="flex items-center justify-between gap-2">
                              <Label className="flex items-center gap-2">
                                <ClipboardList className="w-4 h-4 text-accent" />
                                Lesson surveys
                              </Label>
                              <Button
                                type="button"
                                variant="outline"
                                size="sm"
                                onClick={() => addLessonSurvey(moduleIndex, lessonIndex)}
                              >
                                <Plus className="w-3 h-3 mr-1" />
                                Add survey
                              </Button>
                            </div>
                            <p className="text-xs text-muted-foreground">
                              Add one or more open-ended surveys. Choose when each appears—after a specific slide or at the end of the lesson (before the quiz, if any).
                            </p>
                            {lessonSurveys.length === 0 ? (
                              <p className="text-xs text-muted-foreground italic">No surveys yet.</p>
                            ) : (
                              <div className="space-y-3">
                                {lessonSurveys.map((surveyDraft) => {
                                  const surveyQKey = `${moduleIndex}-${lessonIndex}-${surveyDraft.id}`;
                                  const qSelRaw = activeSurveyQuestionByLesson[surveyQKey] ?? 0;
                                  const qList = surveyDraft.surveyQuestions ?? [];
                                  const qEditIx =
                                    qList.length === 0
                                      ? 0
                                      : Math.min(Math.max(0, qSelRaw), qList.length - 1);
                                  return (
                                    <LessonSurveyCheckpointEditor
                                      key={surveyDraft.id}
                                      survey={surveyDraft}
                                      slideCount={slideCountForSurveys}
                                      activeQuestionIndex={qEditIx}
                                      onActiveQuestionIndexChange={(ix) =>
                                        setActiveSurveyQuestionByLesson((prev) => ({
                                          ...prev,
                                          [surveyQKey]: ix,
                                        }))
                                      }
                                      onChange={(patch) =>
                                        updateLessonSurvey(
                                          moduleIndex,
                                          lessonIndex,
                                          surveyDraft.id,
                                          patch
                                        )
                                      }
                                      onRemove={() =>
                                        removeLessonSurvey(
                                          moduleIndex,
                                          lessonIndex,
                                          surveyDraft.id
                                        )
                                      }
                                      onAddQuestion={() =>
                                        addSurveyQuestion(
                                          moduleIndex,
                                          lessonIndex,
                                          surveyDraft.id
                                        )
                                      }
                                      onRemoveQuestion={(qIndex) =>
                                        removeSurveyQuestion(
                                          moduleIndex,
                                          lessonIndex,
                                          surveyDraft.id,
                                          qIndex
                                        )
                                      }
                                      onUpdateQuestion={(qIndex, value) =>
                                        updateSurveyQuestion(
                                          moduleIndex,
                                          lessonIndex,
                                          surveyDraft.id,
                                          qIndex,
                                          value
                                        )
                                      }
                                    />
                                  );
                                })}
                              </div>
                            )}
                          </div>

                          {(lesson.slides?.length ?? 0) > 0 && lesson.imageUploadStatus === "idle" && (
                            <div className="flex items-center gap-2">
                              <Badge variant="outline" className="text-xs">
                                {lesson.slides!.length} slide(s) — Save course to upload
                              </Badge>
                              <div className="flex items-center gap-2 flex-wrap">
                                <Button
                                  variant="outline"
                                  size="sm"
                                  onClick={() => handlePreviewLesson(moduleIndex, lessonIndex)}
                                >
                                  <Eye className="w-3 h-3 mr-1" />
                                  Preview
                                </Button>
                                <span className="text-xs text-muted-foreground">Save the course to preview.</span>
                              </div>
                            </div>
                          )}

                          {lesson.imageUploadStatus === "success" && lesson.lessonId && (
                            <div className="flex items-center gap-2 flex-wrap">
                              <Badge className="bg-green-500/10 text-green-600 border-green-500/20">
                                <CheckCircle2 className="w-3 h-3 mr-1" />
                                Ready to preview
                              </Badge>
                              <Button
                                variant="outline"
                                size="sm"
                                onClick={() =>
                                  handlePreviewLesson(moduleIndex, lessonIndex)
                                }
                              >
                                <Eye className="w-3 h-3 mr-1" />
                                Preview
                              </Button>
                              <span className="text-xs text-muted-foreground">Save the course to preview.</span>
                            </div>
                          )}

                          {lesson.imageUploadStatus === "error" && (
                            <Badge variant="destructive">
                              <XCircle className="w-3 h-3 mr-1" />
                              Upload failed
                            </Badge>
                          )}
                        </div>
                      </Card>
                      {lessonIndex < module.lessons.length - 1 && (
                        <div className="flex justify-center py-2">
                          <Button
                            type="button"
                            variant="outline"
                            size="sm"
                            className="text-xs"
                            disabled={isMergingLessons || isSaving}
                            onClick={() =>
                              handleMergeLessonWithNext(moduleIndex, lessonIndex)
                            }
                          >
                            {isMergingLessons ? (
                              <Loader2 className="w-3 h-3 mr-1 animate-spin" />
                            ) : (
                              <GitMerge className="w-3 h-3 mr-1" />
                            )}
                            Merge with next lesson
                          </Button>
                        </div>
                      )}
                      </div>
                      );
                    })}
                  </div>
                </div>
              </Card>
            ))}
          </div>
        </TabsContent>

        {/* Assignment Tab */}
        <TabsContent value="assignment" className="space-y-6">
          <Card className="p-6 space-y-4">
            <div className="space-y-2">
              <Label>Assign To</Label>
              <select
                value={assignmentType}
                onChange={(e) => {
                  setAssignmentType(e.target.value as "role" | "user");
                  setSelectedRoles([]);
                  setUserEmailInput("");
                  setUserEmailError(null);
                  setAssignedUsers([]);
                }}
                className="w-full px-3 py-2 border border-border rounded-md bg-background text-foreground"
              >
                <option value="role">Role</option>
                <option value="user">Specific User</option>
              </select>
            </div>

            {assignmentType === "role" ? (
              <div className="space-y-2">
                <Label>Select Roles</Label>
                <div className="space-y-2">
                  {[
                    "Digital Curriculum Students",
                    "Digital Curriculum Alumni",
                    "superAdmin",
                  ].map((role) => (
                    <div key={role} className="flex items-center space-x-2">
                      <input
                        type="checkbox"
                        id={`role-${role}`}
                        checked={selectedRoles.includes(role)}
                        onChange={(e) => {
                          if (e.target.checked) {
                            setSelectedRoles([...selectedRoles, role]);
                          } else {
                            setSelectedRoles(selectedRoles.filter((r) => r !== role));
                          }
                        }}
                        className="rounded border-border"
                      />
                      <Label htmlFor={`role-${role}`} className="text-sm cursor-pointer">
                        {role}
                      </Label>
                    </div>
                  ))}
                </div>
              </div>
            ) : (
              <div className="space-y-2">
                <Label>User emails (add one or more) *</Label>
                <div className="flex gap-2">
                  <Input
                    type="email"
                    placeholder="user@example.com"
                    value={userEmailInput}
                    onChange={(e) => {
                      setUserEmailInput(e.target.value);
                      setUserEmailError(null);
                    }}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") {
                        e.preventDefault();
                        handleValidateEmail();
                      }
                    }}
                    className="flex-1"
                  />
                  <Button
                    variant="outline"
                    onClick={handleValidateEmail}
                    disabled={!userEmailInput.trim()}
                  >
                    Add
                  </Button>
                </div>
                {userEmailError && (
                  <p className="text-sm text-destructive">{userEmailError}</p>
                )}
                {assignedUsers.length > 0 && (
                  <div className="mt-2 space-y-1">
                    <p className="text-xs text-muted-foreground">
                      Assigned users ({assignedUsers.length}):
                    </p>
                    <div className="flex flex-wrap gap-2">
                      {assignedUsers.map((u) => (
                        <Badge
                          key={u.userId}
                          variant="secondary"
                          className="flex items-center gap-1 pr-1"
                        >
                          {u.email}
                          <button
                            type="button"
                            onClick={() => removeAssignedUser(u.userId)}
                            className="ml-1 rounded hover:bg-muted-foreground/20 p-0.5"
                            aria-label={`Remove ${u.email}`}
                          >
                            <X className="w-3 h-3" />
                          </button>
                        </Badge>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            )}
          </Card>

        </TabsContent>

        {/* Preview Tab */}
        <TabsContent value="preview" className="space-y-6">
          <Card className="p-6">
            <h3 className="text-lg font-semibold mb-1">Course Preview</h3>
            <p className="text-sm text-muted-foreground mb-4">Save the course to preview.</p>
            <div className="space-y-4">
              <div>
                <h4 className="font-medium mb-2">Course: {courseTitle || "Untitled"}</h4>
                {courseDescription && (
                  <p className="text-sm text-muted-foreground">{courseDescription}</p>
                )}
              </div>

              <Separator />

              <div className="space-y-3">
                {modules.map((module, index) => (
                  <div key={index} className="p-3 bg-muted/50 rounded">
                    <div className="flex items-center justify-between mb-2">
                      <span className="font-medium">
                        Module {index + 1}: {module.title || "Untitled"}
                      </span>
                      <div className="flex gap-2 text-xs text-muted-foreground">
                        <span>${parseFloat(module.price || "0").toFixed(2)}</span>
                        <span>•</span>
                        <span>{module.durationMonths} months</span>
                        <span>•</span>
                        <span>{module.lessons.length} lessons</span>
                      </div>
                    </div>
                    {module.description && (
                      <p className="text-xs text-muted-foreground mb-2">
                        {module.description}
                      </p>
                    )}
                    <div className="space-y-2">
                      {module.lessons.map((lesson, lessonIndex) => (
                        <div
                          key={lessonIndex}
                          className="p-3 rounded border border-border space-y-2"
                        >
                          <div className="flex items-center justify-between flex-wrap gap-2">
                            <span className="font-medium text-sm">
                              {lesson.title || `Lesson ${lessonIndex + 1}`}
                            </span>
                            {(lesson.slides?.length ?? 0) > 0 && (
                              <div className="flex items-center gap-2">
                                <Button
                                  variant="outline"
                                  size="sm"
                                  onClick={() => handlePreviewLesson(index, lessonIndex)}
                                >
                                  <Eye className="w-3 h-3 mr-1" />
                                  Preview
                                </Button>
                                <span className="text-xs text-muted-foreground">Save the course to preview.</span>
                              </div>
                            )}
                          </div>
                          {(lesson.slides?.length ?? 0) > 0 ? (
                            <p className="text-xs text-muted-foreground mb-1">
                              Use ↑ ↓ to reorder slides (same order as the Modules &amp; Lessons tab).
                            </p>
                          ) : null}
                          <ul className="space-y-1">
                            {lesson.slides?.map((slide, slideIdx) => (
                              <li
                                key={slideIdx}
                                className="flex items-center gap-2 text-sm p-2 rounded bg-muted/50 border border-border"
                              >
                                <GripVertical className="w-4 h-4 text-muted-foreground flex-shrink-0" aria-hidden />
                                <span className="text-xs text-muted-foreground w-5 flex-shrink-0 tabular-nums">
                                  {slideIdx + 1}
                                </span>
                                <Badge variant="outline" className="text-xs flex-shrink-0">
                                  {slide.type === "image" ? "Image" : "Video"}
                                </Badge>
                                <span className="truncate flex-1">
                                  {slide.type === "image"
                                    ? slide.file?.name ?? "Image"
                                    : slide.videoId ?? slide.videoUrl ?? "Video"}
                                </span>
                                <div className="flex items-center flex-shrink-0">
                                  <Button
                                    type="button"
                                    variant="ghost"
                                    size="sm"
                                    className="h-7 w-7 p-0"
                                    title="Move slide up"
                                    onClick={() =>
                                      handleMoveSlide(index, lessonIndex, slideIdx, -1)
                                    }
                                    disabled={slideIdx === 0}
                                  >
                                    <ChevronUp className="w-3 h-3" />
                                  </Button>
                                  <Button
                                    type="button"
                                    variant="ghost"
                                    size="sm"
                                    className="h-7 w-7 p-0"
                                    title="Move slide down"
                                    onClick={() =>
                                      handleMoveSlide(index, lessonIndex, slideIdx, 1)
                                    }
                                    disabled={slideIdx === (lesson.slides?.length ?? 0) - 1}
                                  >
                                    <ChevronDown className="w-3 h-3" />
                                  </Button>
                                </div>
                              </li>
                            ))}
                          </ul>
                          {(!lesson.slides?.length) && (
                            <p className="text-xs text-muted-foreground">
                              No slides. Add slides in Modules & Lessons tab.
                            </p>
                          )}
                          {lesson.imageUploadStatus === "uploading" && (
                            <div className="flex items-center gap-2 text-xs text-muted-foreground">
                              <Loader2 className="w-3 h-3 animate-spin" />
                              Uploading...
                            </div>
                          )}
                          {lesson.imageUploadStatus === "success" && lesson.lessonId && (
                            <Badge variant="outline" className="text-xs bg-green-500/10 text-green-600 border-green-500/20">
                              <CheckCircle2 className="w-3 h-3 mr-1" />
                              Saved
                            </Badge>
                          )}
                          {lesson.imageUploadStatus === "error" && (
                            <Badge variant="destructive" className="text-xs">
                              <XCircle className="w-3 h-3 mr-1" />
                              Upload Failed
                            </Badge>
                          )}
                        </div>
                      ))}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          </Card>
        </TabsContent>

        {/* Product Keys Tab */}
        <TabsContent value="productKeys" className="space-y-6">
          <CourseProductKeysPanel courseId={createdCourseId ?? editingCourseId} />
        </TabsContent>
      </Tabs>

      {/* Action Buttons */}
      <div className="flex items-center justify-between mt-6 pt-6 border-t border-border">
        <div className="flex items-center gap-2">
          <Button onClick={() => navigate("/admin")} variant="ghost">
            Cancel
          </Button>
          {editingCourseId && (
            <Button
              type="button"
              variant="outline"
              className="text-destructive border-destructive hover:bg-destructive/10"
              onClick={() => setDeleteConfirmOpen(true)}
              disabled={isSaving || isPublishing}
            >
              <Trash2 className="w-4 h-4 mr-2" />
              Delete course
            </Button>
          )}
        </div>

        <div className="flex gap-2">
          {editingCourseId && (
            <Button
              onClick={handlePublishUpdate}
              disabled={!courseTitle.trim() || isSaving || isPublishing || isPushingUpdate}
              variant="outline"
              title="Save edits and push the latest content to everyone assigned. Completed learners are re-opened to finish the new material."
            >
              {isPushingUpdate ? (
                <>
                  <Loader2 className="w-4 h-4 mr-2 animate-spin" />
                  Pushing update...
                </>
              ) : (
                <>
                  <Upload className="w-4 h-4 mr-2" />
                  Push update to assignees
                </>
              )}
            </Button>
          )}

          <Button
            onClick={handleSaveCourse}
            disabled={!courseTitle.trim() || isSaving || isPublishing}
            variant="outline"
          >
            {isSaving ? (
              <>
                <Loader2 className="w-4 h-4 mr-2 animate-spin" />
                Saving...
              </>
            ) : (
              <>
                <Save className="w-4 h-4 mr-2" />
                Save Draft
              </>
            )}
          </Button>

          <Button
            onClick={handlePublishCourse}
            disabled={!courseTitle.trim() || isSaving || isPublishing}
            className="bg-accent hover:bg-accent/90"
          >
            {isPublishing ? (
              <>
                <Loader2 className="w-4 h-4 mr-2 animate-spin" />
                Publishing...
              </>
            ) : (
              <>
                <Send className="w-4 h-4 mr-2" />
                Publish Course
              </>
            )}
          </Button>
        </div>
      </div>

      {/* Preview Dialog */}
      <Dialog open={isPreviewOpen} onOpenChange={setIsPreviewOpen}>
        <DialogContent className="max-w-6xl max-h-[90vh] overflow-y-auto">
          <DialogHeader>
            <DialogTitle>Lesson Preview</DialogTitle>
          </DialogHeader>
          {(curriculumId && previewModuleId && (previewLessonId || (previewLessonSlides?.length ?? 0) > 0)) && (
            <LessonPreview
              curriculumId={curriculumId}
              lessonId={previewLessonId}
              moduleId={previewModuleId}
              lessonTitle={previewLessonTitle}
              localSlides={previewLessonSlides ?? undefined}
            />
          )}
        </DialogContent>
      </Dialog>

      {/* Delete course confirmation */}
      <Dialog open={deleteConfirmOpen} onOpenChange={setDeleteConfirmOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Delete course?</DialogTitle>
          </DialogHeader>
          <p className="text-muted-foreground">
            This will permanently delete the course. Progress and assignments will be lost. This cannot be undone.
          </p>
          <div className="flex justify-end gap-2 pt-4">
            <Button variant="outline" onClick={() => setDeleteConfirmOpen(false)} disabled={isDeleting}>
              Cancel
            </Button>
            <Button
              variant="destructive"
              onClick={handleDeleteCourse}
              disabled={isDeleting}
            >
              {isDeleting ? <Loader2 className="w-4 h-4 animate-spin mr-2" /> : <Trash2 className="w-4 h-4 mr-2" />}
              Delete
            </Button>
          </div>
        </DialogContent>
      </Dialog>

      <AddVideoSlideDialog
        open={videoDialogTarget !== null}
        onOpenChange={(open) => {
          if (!open) setVideoDialogTarget(null);
        }}
        onAdd={(input) => {
          if (!videoDialogTarget) return;
          handleAddSlideVideo(
            videoDialogTarget.moduleIndex,
            videoDialogTarget.lessonIndex,
            input
          );
          setVideoDialogTarget(null);
        }}
      />

      {popupsEditorTarget && (() => {
        const slide =
          modules[popupsEditorTarget.moduleIndex]?.lessons[popupsEditorTarget.lessonIndex]
            ?.slides?.[popupsEditorTarget.slideIndex];
        if (!slide?.imagePreviewUrl) return null;
        return (
          <SlidePopupsEditor
            open
            onOpenChange={(open) => {
              if (!open) setPopupsEditorTarget(null);
            }}
            imageSrc={slide.imagePreviewUrl}
            imageAlt={slide.file?.name}
            popups={slide.popups ?? []}
            onSave={(popups) =>
              handleSaveSlidePopups(
                popupsEditorTarget.moduleIndex,
                popupsEditorTarget.lessonIndex,
                popupsEditorTarget.slideIndex,
                popups
              )
            }
          />
        );
      })()}

      {linksEditorTarget && (() => {
        const slide =
          modules[linksEditorTarget.moduleIndex]?.lessons[linksEditorTarget.lessonIndex]
            ?.slides?.[linksEditorTarget.slideIndex];
        if (!slide || slide.type !== "image") return null;
        return (
          <SlideLinksEditor
            key={`${linksEditorTarget.moduleIndex}-${linksEditorTarget.lessonIndex}-${linksEditorTarget.slideIndex}`}
            open
            onOpenChange={(open) => {
              if (!open) setLinksEditorTarget(null);
            }}
            imageSrc={slide.imagePreviewUrl}
            imageAlt={slide.file?.name}
            links={slide.links ?? []}
            onSave={(links) =>
              handleSaveSlideLinks(
                linksEditorTarget.moduleIndex,
                linksEditorTarget.lessonIndex,
                linksEditorTarget.slideIndex,
                links
              )
            }
          />
        );
      })()}
    </div>
  );
}

function LessonPreview({
  curriculumId,
  lessonId,
  moduleId,
  lessonTitle,
  localSlides,
}: {
  curriculumId: string;
  lessonId: string | null;
  moduleId: string;
  lessonTitle: string;
  localSlides?: DraftSlide[] | null;
}) {
  const [lesson, setLesson] = useState<Lesson | null>(null);
  const [slides, setSlides] = useState<Slide[]>([]);
  const [lessonImages, setLessonImages] = useState<LessonImage[]>([]);
  const [lessonContent, setLessonContent] = useState<LessonContentSlide[]>([]);
  const [allBlocks, setAllBlocks] = useState<Map<string, Block[]>>(new Map());
  const [currentSlideIndex, setCurrentSlideIndex] = useState(0);
  const [loading, setLoading] = useState(!!lessonId);

  const useLocalSlides = !lessonId && (localSlides?.length ?? 0) > 0;
  const isMediaLesson = lesson?.content_type === "media";
  const isImageLesson = lesson?.content_type === "images";

  const itemCount = useLocalSlides
    ? localSlides!.length
    : isMediaLesson
      ? lessonContent.length
      : isImageLesson
        ? lessonImages.length
        : slides.length;

  useEffect(() => {
    if (!lessonId || !curriculumId || !moduleId) {
      setLoading(false);
      return;
    }
    const loadPreview = async () => {
      try {
        setLoading(true);
        const chapters = await getChapters(curriculumId, moduleId);
        const chapterId = chapters.length > 0 ? chapters[0].id || "" : "";
        if (!chapterId) throw new Error("No chapter found");

        const lessonData = await getLesson(
          curriculumId,
          moduleId,
          chapterId,
          lessonId
        );
        if (lessonData) {
          setLesson(lessonData);
          if (lessonData.content_type === "media") {
            const content = await getLessonContent(
              curriculumId,
              moduleId,
              chapterId,
              lessonId
            );
            setLessonContent(content);
          } else if (lessonData.content_type === "images") {
            const images = await getLessonImages(
              curriculumId,
              moduleId,
              chapterId,
              lessonId
            );
            setLessonImages(images);
          } else {
            const slidesData = await getSlides(
              curriculumId,
              moduleId,
              chapterId,
              lessonId
            );
            setSlides(slidesData);
            const blocksMap = new Map<string, Block[]>();
            for (const slide of slidesData) {
              if (slide.id) {
                const slideBlocks = await getBlocks(
                  curriculumId,
                  moduleId,
                  chapterId,
                  lessonId,
                  slide.id
                );
                blocksMap.set(slide.id, slideBlocks);
              }
            }
            setAllBlocks(blocksMap);
          }
        }
      } catch (error) {
        console.error("Error loading preview:", error);
      } finally {
        setLoading(false);
      }
    };
    loadPreview();
  }, [curriculumId, lessonId, moduleId]);

  if (loading) {
    return (
      <div className="flex items-center justify-center h-64">
        <Loader2 className="w-8 h-8 animate-spin" />
      </div>
    );
  }

  if (!useLocalSlides && !lesson) {
    return <p className="text-muted-foreground">Lesson not found.</p>;
  }

  if (itemCount === 0) {
    return (
      <p className="text-muted-foreground">
        {useLocalSlides ? "No slides added yet." : "No content in this lesson yet."}
      </p>
    );
  }

  const displayTitle = useLocalSlides ? lessonTitle : (lesson?.title ?? lessonTitle);

  // Render current slide: local (draft), media (saved), or image/slides (saved)
  const renderCurrentSlide = () => {
    if (useLocalSlides && localSlides) {
      const s = localSlides[currentSlideIndex];
      if (!s) return null;
      if (s.type === "image") {
        const src = s.imagePreviewUrl;
        if (!src) {
          return (
            <div className="w-full min-h-[400px] bg-black flex items-center justify-center p-6">
              <span className="text-gray-500">Image (preview after save)</span>
            </div>
          );
        }
        return (
          <SlideImageWithPopups
            src={src}
            alt={s.file?.name ?? "Slide"}
            popups={s.popups}
          />
        );
      }
      const previewVideoUrl =
        s.videoPreviewUrl ?? s.existingVideoUrl ?? s.videoUrl;
      return (
        <MediaVideoBlock
          videoProvider={s.videoProvider}
          videoId={s.videoId}
          videoUrl={previewVideoUrl}
          caption={s.caption}
        />
      );
    }
    if (isMediaLesson && lessonContent[currentSlideIndex]) {
      const c = lessonContent[currentSlideIndex];
      if (c.type === "image") {
        return (
          <SlideImageWithPopups
            src={c.image_url!}
            alt={c.alt_text ?? "Slide"}
            popups={c.popups}
          />
        );
      }
      return (
        <MediaVideoBlock
          videoProvider={c.video_provider}
          videoId={c.video_id}
          videoUrl={c.video_url}
          caption={c.caption}
        />
      );
    }
    if (isImageLesson && lessonImages[currentSlideIndex]) {
      const img = lessonImages[currentSlideIndex];
      return (
        <div className="w-full min-h-[400px] bg-black flex items-center justify-center p-6">
          <img
            src={img.image_url}
            alt={img.alt_text ?? "Slide"}
            className="max-w-full max-h-[70vh] object-contain"
          />
        </div>
      );
    }
    const currentSlide = slides[currentSlideIndex];
    const slideBlocks = currentSlide?.id ? allBlocks.get(currentSlide.id) || [] : [];
    if (currentSlide) {
      return (
        <div className="border border-border rounded-lg p-6 bg-card min-h-[400px]">
          <SlideRenderer slide={currentSlide} blocks={slideBlocks} />
        </div>
      );
    }
    return null;
  };

  return (
    <div className="space-y-4">
      <p className="text-sm font-medium text-foreground">{displayTitle}</p>
      <div className="border border-border rounded-lg overflow-hidden bg-black min-h-[400px]">
        {renderCurrentSlide()}
      </div>
      <div className="flex items-center justify-between">
        <Button
          variant="outline"
          onClick={() => setCurrentSlideIndex(Math.max(0, currentSlideIndex - 1))}
          disabled={currentSlideIndex === 0}
        >
          Previous
        </Button>
        <span className="text-sm text-muted-foreground">
          {currentSlideIndex + 1} of {itemCount}
        </span>
        <Button
          variant="outline"
          onClick={() =>
            setCurrentSlideIndex(Math.min(itemCount - 1, currentSlideIndex + 1))
          }
          disabled={currentSlideIndex >= itemCount - 1}
        >
          Next
        </Button>
      </div>
    </div>
  );
}
